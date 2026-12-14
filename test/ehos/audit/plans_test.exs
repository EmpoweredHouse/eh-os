defmodule Ehos.Audit.PlansTest do
  # The audit record, narrowed to a place or to its refusals, finds its page through an index made
  # for it. Walking back through the whole record by time took 0.2 to 0.7 seconds a page at 5
  # million rows when the rows that match were few or old (#2493, where the measurements are).
  use Ehos.DataCase, async: true, group: :audit_statistics

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Audit
  alias Ehos.Audit.Event

  @moduletag evidence: "D-39"

  @rows 20_000

  # The table gets statistics of its own, as Ehos.Repo.PruneTest's do: on a table the planner
  # thinks empty, every plan is a sequential scan. The rows come in time order, as a record's do,
  # across 40 applications, since a generic plan expects each application's share of the rows.
  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    [retired | busy] = applications!(40)
    [production, gone] = for _ <- 1..2, do: environment_fixture()
    start = DateTime.add(DateTime.utc_now(), -730 * 86_400, :second)

    rows =
      for n <- 1..@rows do
        # The retired application and environment acted in the oldest 20% of the record only, and
        # every refusal is there too: the reads that walked back through the whole record by time.
        refused? = n <= 4_000 and rem(n, 33) == 0

        {application, environment} =
          cond do
            n <= 2_000 -> {retired, nil}
            n <= 4_000 -> {Enum.at(busy, rem(n, 39)), gone}
            rem(n, 3) == 0 -> {nil, nil}
            rem(n, 5) == 0 -> {Enum.at(busy, rem(n, 39)), production}
            true -> {Enum.at(busy, rem(n, 39)), nil}
          end

        %{
          id: Ecto.UUID.generate(),
          occurred_at: DateTime.add(start, n * 3_000, :second),
          via: :api,
          action: "manifest.submit",
          outcome: if(refused?, do: :refused, else: :allowed),
          reason: if(refused?, do: "missing_capability"),
          application_id: application && application.id,
          environment_id: environment && environment.id,
          details: %{}
        }
      end

    for chunk <- Enum.chunk_every(rows, 5_000), do: Repo.insert_all(Event, chunk)
    Repo.query!("ANALYZE audit_events")

    reader = person_fixture()
    bind_role(reader, "ehos.application_administrator", {:application, retired.id})
    # Two places whose rows are all old: the retired application, and another in the retired
    # environment.
    of_two = person_fixture()
    bind_role(of_two, "ehos.application_administrator", {:application, retired.id})
    bind_role(of_two, "ehos.application_administrator", {:application, hd(busy).id, gone.id})

    %{
      platform: Scope.for_person(administrator),
      reader: Scope.for_person(reader),
      of_two: Scope.for_person(of_two),
      retired: retired,
      gone: gone
    }
  end

  # A database that built this index before it left out the platform's rows keeps it under the
  # same name, and every plan above passes on it.
  test "the application index leaves out the platform's rows" do
    %{rows: [[predicate]]} =
      Repo.query!(
        "SELECT pg_get_expr(indpred, indrelid) FROM pg_index " <>
          "WHERE indexrelid = 'audit_events_application_id_occurred_at_id_index'::regclass"
      )

    assert predicate == "(application_id IS NOT NULL)"
  end

  for mode <- [:generic, :custom] do
    @mode mode

    test "a retired application's page is read through its index (#{mode} plan)", c do
      assert plan(c.platform, [where: {:application, c.retired.id}], @mode) =~
               "using audit_events_application_id_occurred_at_id_index on audit_events"
    end

    test "the page of the reader of a retired application is read through its index (#{mode} plan)",
         c do
      assert plan(c.reader, [], @mode) =~
               "using audit_events_application_id_occurred_at_id_index on audit_events"
    end

    test "a retired environment's page is read through its index (#{mode} plan)", c do
      assert plan(c.platform, [where: {:environment, c.gone.id}], @mode) =~
               "using audit_events_environment_id_occurred_at_id_index on audit_events"
    end

    test "the refusals of the installation are read through their index (#{mode} plan)", c do
      assert plan(c.platform, [outcome: :refused], @mode) =~
               "using audit_events_refused_index on audit_events"
    end

    test "a retired application's refusals are read through their index (#{mode} plan)", c do
      assert plan(c.reader, [outcome: :refused], @mode) =~
               "using audit_events_application_refused_index on audit_events"
    end

    test "the page of a reader of two places merges a page of each, read in order (#{mode} plan)",
         c do
      plan = plan(c.of_two, [], @mode)

      # A plan the helper turns off is still chosen when no other serves, so each of the two places
      # is read backwards through its index, and nothing sorts or scans the table.
      assert plan =~ "Merge Append"

      assert length(
               Regex.scan(
                 ~r/Index Scan Backward using audit_events_application_id_occurred_at_id_index /,
                 plan
               )
             ) == 2

      refute plan =~ ~r/(^|->  )(Incremental )?Sort$|Seq Scan|Bitmap/m
      refute plan =~ "audit_events_occurred_at_index"
    end
  end

  defp applications!(count) do
    now = DateTime.utc_now(:second)

    {^count, applications} =
      Repo.insert_all(
        Application,
        for(
          _ <- 1..count,
          do: %{name: "plans#{System.unique_integer([:positive])}", inserted_at: now}
        ),
        returning: [:id]
      )

    applications
  end

  # The plan of the statement list_events/3 sends. A prepared statement makes custom plans, which
  # know its parameters, and may settle on a generic plan, which knows none of them.
  #
  # The plan may not read the whole table: at 20,000 rows that is a fair choice, at millions it is
  # not. Nor may it take a bitmap scan, which reads an index in no order and sorts after. So the
  # plan names the index that gives the page its order: the place's own, or the record's time,
  # walked back until the page is full.
  defp plan(scope, opts, mode) do
    {sql, params} =
      statement(fn -> {:ok, _} = Audit.list_events(scope, fn _ids -> %{} end, opts) end)

    name = "audit_plan_#{System.unique_integer([:positive])}"
    values = Enum.map_join(params, ", ", &literal/1)

    Repo.query!("SET LOCAL plan_cache_mode = force_#{mode}_plan")
    # The question is whether an index gives the page in its order, not which plan the costs pick:
    # each test's rows are rolled back, and the dead rows they leave in the shared test database
    # move the costs from run to run, until a walk back by time with a sort looks cheaper. A plan
    # that must sort the rows, or read the whole table, is chosen only when no index can serve.
    Repo.query!("SET LOCAL enable_seqscan = off")
    Repo.query!("SET LOCAL enable_bitmapscan = off")
    Repo.query!("SET LOCAL enable_sort = off")
    Repo.query!("SET LOCAL enable_incremental_sort = off")
    Repo.query!("PREPARE #{name} AS " <> sql)
    # Not in an `after`: a failed EXPLAIN aborts the transaction, and a DEALLOCATE then would hide
    # its error. The statement left prepared on the connection has a name no other test uses.
    plan = Repo.query!("EXPLAIN (COSTS OFF) EXECUTE #{name}(#{values})").rows
    Repo.query!("DEALLOCATE #{name}")
    Enum.map_join(plan, "\n", &hd/1)
  end

  # EXECUTE takes its values in its own text: the ids the query compares, and the page's limit.
  defp literal(<<_::128>> = uuid), do: "'#{Ecto.UUID.load!(uuid)}'"
  defp literal(limit) when is_integer(limit), do: Integer.to_string(limit)

  defp statement(fun) do
    test = self()
    handler = "audit-plans-#{System.unique_integer([:positive])}"

    :ok =
      :telemetry.attach(
        handler,
        [:ehos, :repo, :query],
        fn _event, _measurements, %{query: sql, params: params}, _config ->
          if self() == test and sql =~ ~s(FROM "audit_events"),
            do: send(test, {:statement, sql, params})
        end,
        nil
      )

    try do
      fun.()
    after
      :telemetry.detach(handler)
    end

    assert_received {:statement, sql, params}
    {sql, params}
  end
end
