defmodule Ehos.Audit.PlansTest do
  # The audit record, narrowed to a place or to its refusals, finds its page through an index made
  # for it when the rows that match are few or old. Walking back through the whole record by time
  # took 0.2 to 0.7 seconds a page at 5 million rows (#2493, where the measurements are).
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

    %{
      platform: Scope.for_person(administrator),
      reader: Scope.for_person(reader),
      retired: retired,
      gone: gone
    }
  end

  for mode <- [:generic, :custom] do
    @mode mode

    test "a retired application's page is not found by walking the record (#{mode} plan)", c do
      assert reads_by_place?(plan(c.platform, [where: {:application, c.retired.id}], @mode))
    end

    test "the page of the reader of a retired application is not found by walking the record (#{mode} plan)",
         c do
      assert reads_by_place?(plan(c.reader, [], @mode))
    end

    test "a retired environment's page is not found by walking the record (#{mode} plan)", c do
      assert reads_by_place?(plan(c.platform, [where: {:environment, c.gone.id}], @mode))
    end

    test "the refusals of the installation are not found by walking the record (#{mode} plan)",
         c do
      assert reads_by_place?(plan(c.platform, [outcome: :refused], @mode))
    end

    test "a retired application's refusals are not found by walking the record (#{mode} plan)",
         c do
      assert reads_by_place?(plan(c.reader, [outcome: :refused], @mode))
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

  # A plan that reads the place's rows or the refusals through an index of their own, rather than
  # walking back through the whole record by time until the page is full.
  defp reads_by_place?(plan),
    do: not (plan =~ "audit_events_occurred_at_index" or plan =~ "Seq Scan")

  # The plan of the statement list_events/3 sends. A prepared statement makes custom plans, which
  # know its parameters, and may settle on a generic plan, which knows none of them.
  defp plan(scope, opts, mode) do
    {sql, params} =
      statement(fn -> {:ok, _} = Audit.list_events(scope, fn _ids -> %{} end, opts) end)

    name = "audit_plan_#{System.unique_integer([:positive])}"
    values = Enum.map_join(params, ", ", &literal/1)

    Repo.query!("SET LOCAL plan_cache_mode = force_#{mode}_plan")
    Repo.query!("PREPARE #{name} AS " <> sql)

    try do
      Repo.query!("EXPLAIN (COSTS OFF) EXECUTE #{name}(#{values})").rows
      |> Enum.map_join("\n", &hd/1)
    after
      Repo.query!("DEALLOCATE #{name}")
    end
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
