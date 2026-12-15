defmodule Ehos.Audit.PlansTest do
  # The audit record, narrowed to a place or to its refusals, finds its page through an index made
  # for it. Walking back through the whole record by time took 0.2 to 0.7 seconds a page at 5
  # million rows when the rows that match were few or old (#2493, where the measurements are).
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Audit
  alias Ehos.Audit.Event

  @moduletag evidence: "D-39"

  @rows 20_000

  # The table gets statistics of its own: on a table the planner thinks empty, every plan is a
  # sequential scan. The rows come in time order, as a record's do, across 40 applications, since a
  # generic plan expects each application's share of the rows.
  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    reader = person_fixture()
    [retired | busy] = applications!(40)
    bind_role(reader, "ehos.application_administrator", {:application, retired.id})
    [production, gone] = for _ <- 1..2, do: environment_fixture()
    environment_reader = person_fixture()

    bind_role(
      environment_reader,
      "ehos.application_administrator",
      {:application, retired.id, gone.id}
    )

    # A reader of an environment with no refusals, of an application that has some elsewhere.
    quiet_reader = person_fixture()

    bind_role(
      quiet_reader,
      "ehos.application_administrator",
      {:application, hd(busy).id, production.id}
    )

    # Two places whose rows are all old: the retired application, and another in the retired
    # environment.
    of_two = person_fixture()
    bind_role(of_two, "ehos.application_administrator", {:application, retired.id})
    bind_role(of_two, "ehos.application_administrator", {:application, hd(busy).id, gone.id})
    fresh_record!()
    start = DateTime.add(DateTime.utc_now(), -730 * 86_400, :second)

    rows =
      for n <- 1..@rows do
        # The retired application and environment acted in the oldest 20% of the record only, and
        # every refusal is there too: the reads that walked back through the whole record by time.
        # The retired application, and the first busy one, also have refusals outside the
        # environment a reader of theirs is bound in: there the index of an application's refusals
        # costs more than the one by application and environment, not the same (#2510).
        refused? =
          n <= 4_000 and
            (rem(n, 33) == 0 or (n <= 2_000 and rem(n, 6) == 3) or
               (n > 2_000 and rem(n, 39) == 0))

        {application, environment} =
          cond do
            n <= 2_000 -> {retired, if(rem(n, 2) == 0, do: gone)}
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

    %{
      platform: Scope.for_person(administrator),
      reader: Scope.for_person(reader),
      environment_reader: Scope.for_person(environment_reader),
      quiet_reader: Scope.for_person(quiet_reader),
      of_two: Scope.for_person(of_two),
      # A row halfway through the retired places' rows, where a later page starts.
      before: rows |> Enum.at(999) |> then(&{&1.occurred_at, &1.id}),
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
          "WHERE indexrelid = to_regclass(current_schema() || " <>
          "'.audit_events_application_id_occurred_at_id_index')"
      )

    assert predicate == "(application_id IS NOT NULL)"
  end

  # A reader bound in one environment reads it through either of two indexes that give its rows
  # in order: the environment's own, with the application as a filter, or the one by application
  # and environment, with both fixed. Either is right; the walk back by time is not.
  @environment_index ~r/using audit_events_(environment_id_occurred_at_id|application_id_environment_id_occurred_at)_index on audit_events/

  # A later page seeks its cursor in an index: through the place's, or, when few rows are older
  # than the cursor, through the time's, those rows then sorted. Never a walk from the place's
  # newest row with the cursor as a filter, which reads every row of the place newer than it.
  @cursor_sought ~r/Index Cond: [^\n]*(occurred_at <=|ROW\(occurred_at, id\) <)/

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

    test "the page of the reader of a retired application's environment is read through its index (#{mode} plan)",
         c do
      assert plan(c.environment_reader, [], @mode) =~
               @environment_index
    end

    test "a later page of a retired application starts at its cursor (#{mode} plan)", c do
      assert plan(c.platform, [where: {:application, c.retired.id}, before: c.before], @mode) =~
               @cursor_sought
    end

    test "a later page of the reader of a retired application starts at its cursor (#{mode} plan)",
         c do
      assert plan(c.reader, [before: c.before], @mode) =~ @cursor_sought
    end

    test "a later page of a retired environment starts at its cursor (#{mode} plan)", c do
      assert plan(c.platform, [where: {:environment, c.gone.id}, before: c.before], @mode) =~
               @cursor_sought
    end

    test "a later page of the reader of a retired application's environment starts at its cursor (#{mode} plan)",
         c do
      assert plan(c.environment_reader, [before: c.before], @mode) =~ @cursor_sought
    end

    test "the page of the reader of an environment that names its application is read through its index (#{mode} plan)",
         c do
      assert plan(c.environment_reader, [where: {:application, c.retired.id}], @mode) =~
               @environment_index
    end

    # #2510: the application and the environment fixed, so the page ends where the environment's
    # refusals do, not after all of the application's refusals or all of the environment's rows.
    test "the refusals of the reader of a retired application's environment are read through their index (#{mode} plan)",
         c do
      assert plan(c.environment_reader, [outcome: :refused], @mode) =~
               "using audit_events_application_environment_refused_index on audit_events"
    end

    test "a later page of the refusals of the reader of a retired application's environment starts at its cursor (#{mode} plan)",
         c do
      plan = plan(c.environment_reader, [outcome: :refused, before: c.before], @mode)

      assert plan =~ "using audit_events_application_environment_refused_index on audit_events"
      assert plan =~ @cursor_sought
    end

    test "a later page of the refusals of a retired application narrowed to its environment starts at its cursor (#{mode} plan)",
         c do
      plan =
        plan(
          c.reader,
          [where: {:environment, c.gone.id}, outcome: :refused, before: c.before],
          @mode
        )

      assert plan =~ "using audit_events_application_environment_refused_index on audit_events"
      assert plan =~ @cursor_sought
    end

    test "the refusals of a retired application narrowed to its environment are read through their index (#{mode} plan)",
         c do
      assert plan(c.reader, [where: {:environment, c.gone.id}, outcome: :refused], @mode) =~
               "using audit_events_application_environment_refused_index on audit_events"
    end

    test "the refusals of the reader of an environment that has none are read through their index (#{mode} plan)",
         c do
      assert plan(c.quiet_reader, [outcome: :refused], @mode) =~
               "using audit_events_application_environment_refused_index on audit_events"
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

    # D-234: each place's page is read through its own index, place first, and sorted by time
    # before the merge. A sort of one page a place is the cost; the walk back by time through the
    # whole record, which the retired places tempt the planner into, is the failure.
    test "the page of a reader of two places merges a page of each (#{mode} plan)", c do
      plan = plan(c.of_two, [], @mode)

      assert plan =~ "Index Scan Backward using audit_events_application_id_occurred_at_id_index "

      assert plan =~
               "Index Scan Backward using audit_events_application_id_environment_id_occurred_at_index "

      refute plan =~ ~r/Seq Scan|Bitmap/
      refute plan =~ "audit_events_occurred_at_index"
    end

    test "a later page of a reader of two places starts at its cursor in each place (#{mode} plan)",
         c do
      assert length(Regex.scan(@cursor_sought, plan(c.of_two, [before: c.before], @mode))) == 2
    end

    test "the refusals of a reader of two places are read through their indexes (#{mode} plan)",
         c do
      plan = plan(c.of_two, [outcome: :refused], @mode)

      assert plan =~ "using audit_events_application_refused_index "
      assert plan =~ "using audit_events_application_environment_refused_index "
      refute plan =~ ~r/audit_events_(occurred_at|refused)_index/
    end

    test "a reader of two places narrowed to one environment reads it through its index (#{mode} plan)",
         c do
      plan = plan(c.of_two, [where: {:environment, c.gone.id}], @mode)

      assert length(
               Regex.scan(
                 ~r/using audit_events_application_id_environment_id_occurred_at_index /,
                 plan
               )
             ) == 2

      refute plan =~ "audit_events_occurred_at_index"
    end
  end

  # #2511: the plans are read on a table that holds the test's rows only, with every index the
  # migrations built on audit_events, under its own name. On audit_events itself, every test that
  # wrote to it and rolled back left its rows dead in its pages, which ANALYZE counts outside any
  # transaction: 82,000 pages for 20,000 rows on a test database after a few runs, and plans that
  # changed with them. A temporary table of the same name is read first, by this test's transaction
  # only, and goes with it.
  defp fresh_record! do
    %{rows: indexes} =
      Repo.query!(
        "SELECT indexdef FROM pg_indexes " <>
          "WHERE schemaname = current_schema() AND tablename = 'audit_events'"
      )

    Repo.query!("CREATE TEMPORARY TABLE audit_events (LIKE audit_events INCLUDING DEFAULTS)")

    for [index] <- indexes,
        do:
          Repo.query!(
            String.replace(index, ~r/ ON \S+\.audit_events /, " ON pg_temp.audit_events ")
          )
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
  # walked back until the page is full. Sorts stay on: the walk back by time sorts what it finds,
  # and a test with sorts off passes the read that takes it (#2511). fresh_record!/0 keeps the
  # costs still from run to run instead.
  defp plan(scope, opts, mode) do
    {sql, params} =
      statement(fn -> {:ok, _} = Audit.list_events(scope, fn _ids -> %{} end, opts) end)

    name = "audit_plan_#{System.unique_integer([:positive])}"
    values = Enum.map_join(params, ", ", &literal/1)

    Repo.query!("SET LOCAL plan_cache_mode = force_#{mode}_plan")
    Repo.query!("SET LOCAL enable_seqscan = off")
    Repo.query!("SET LOCAL enable_bitmapscan = off")

    Repo.query!("PREPARE #{name} AS " <> sql)
    # Not in an `after`: a failed EXPLAIN aborts the transaction, and a DEALLOCATE then would hide
    # its error. The statement left prepared on the connection has a name no other test uses.
    plan = Repo.query!("EXPLAIN (COSTS OFF) EXECUTE #{name}(#{values})").rows
    Repo.query!("DEALLOCATE #{name}")
    Enum.map_join(plan, "\n", &hd/1)
  end

  # EXECUTE takes its values in its own text: the ids the query compares, each place's as an array,
  # a later page's cursor, and the page's limit.
  defp literal(<<_::128>> = uuid), do: "'#{Ecto.UUID.load!(uuid)}'"
  defp literal([<<_::128>> = uuid]), do: "'{#{Ecto.UUID.load!(uuid)}}'"
  defp literal(%DateTime{} = at), do: "'#{DateTime.to_iso8601(at)}'"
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
