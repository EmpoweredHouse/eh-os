defmodule Ehos.ReleaseResourcesTest do
  # D-54: bin/migrate registers the data resources the chart lists, from the governance role's
  # configuration, after the migrations.
  use Ehos.DataCase, async: true

  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures

  alias Ehos.Release
  alias Ehos.Resources

  @moduletag evidence: "D-54"

  test "registers the chart's list" do
    assert Release.register_resources([
             %{name: "shared", kind: "postgres", provider: "cloudnativepg", version: 18}
           ]) == :ok

    assert Resources.get_resource_by_name("shared").version == 18
  end

  # bin/migrate's call: the list config/runtime.exs read from the environment, none where it names
  # none, as in CI; a developer's shell may name some.
  test "registers the list the release read from its environment" do
    listed = System.get_env() |> Resources.from_env!() |> Keyword.get(:entries, [])

    assert Release.register_resources() == :ok

    assert Enum.map(Resources.list_resources(), & &1.name) |> Enum.sort() ==
             listed |> Enum.map(& &1.name) |> Enum.sort()
  end

  # D-170: the last check before the new governance plane starts; it does not start.
  test "fails when the chart moves a database a resource binding names" do
    name = "ext-#{System.unique_integer([:positive])}"

    entry = %{
      name: name,
      kind: "postgres",
      provider: "external",
      version: 17,
      host: "billing-db.example.com",
      port: 5432,
      database: "apps",
      session_connections: 0
    }

    assert Release.register_resources([entry]) == :ok

    default_binding_fixture(
      environment_fixture(%{type: "production"}),
      Resources.get_resource_by_name(name)
    )

    assert_raise RuntimeError, ~r/the provider of, #{name}, which resource bindings name/, fn ->
      Release.register_resources([%{entry | host: "billing-db2.example.com"}])
    end
  end

  # D-187: as the last check, a removal too.
  test "fails when the chart takes away a database outside that a resource binding names" do
    entry = bound_outside()

    assert_raise RuntimeError, ~r/#{entry.name}, which resource bindings name/, fn ->
      Release.register_resources([])
    end
  end

  # D-192: the last check, for a binding made after the check before the upgrade read them.
  test "fails when the chart marks gone a database a live environment's binding names" do
    entry = bound_outside()

    assert_raise RuntimeError, ~r/The chart marks #{entry.name} gone/, fn ->
      Release.register_resources([Map.put(entry, :gone, true)])
    end

    assert [%{reason: "gone_bound"}] =
             Repo.all(
               from e in Ehos.Audit.Event,
                 where: e.action == "resource.register" and e.outcome == :refused
             )
  end

  describe "the check before an upgrade" do
    # D-192: a live environment bound there is removed or unbound first.
    test "refuses a list that marks gone a database a live environment's binding names" do
      entry = bound_outside()

      error =
        assert_raise RuntimeError, fn -> Release.refuse_moves([Map.put(entry, :gone, true)]) end

      assert Exception.message(error) ==
               "The chart marks #{entry.name} gone, which resource bindings of environments " <>
                 "that are not removed name. Remove each such environment, or unbind it, " <>
                 "first: its data there is kept. Then upgrade again. Helm changes nothing of " <>
                 "the release."
    end

    test "passes a list that marks gone a database only a removed environment's binding names" do
      entry = bound_outside()
      [binding] = Repo.all(Ehos.Resources.Binding)
      environment = Repo.get!(Ehos.Environments.Environment, binding.environment_id)
      Repo.update!(Ecto.Changeset.change(environment, removed_at: DateTime.utc_now(:second)))

      assert ExUnit.CaptureIO.capture_io(fn ->
               assert Release.refuse_moves([Map.put(entry, :gone, true)]) == :ok
             end) =~ "move no database"

      assert Release.register_resources([Map.put(entry, :gone, true)]) == :ok
    end

    # D-187: what the chart's Job before an upgrade runs, with the new list.
    test "refuses a list that takes away a database outside that a resource binding names" do
      entry = bound_outside()

      error = assert_raise RuntimeError, fn -> Release.refuse_moves([]) end

      assert Exception.message(error) ==
               "The chart takes away, or changes the host, the port, the database or the " <>
                 "provider of, #{entry.name}, which resource bindings name, so their workloads " <>
                 "would reach a database without their schema, or none. Put each entry back as " <>
                 "it was, and upgrade again. Helm changes nothing of the release."
    end

    test "refuses a list that moves a database a resource binding names, and writes nothing" do
      entry = bound_outside()
      events = Repo.aggregate(Ehos.Audit.Event, :count)

      assert_raise RuntimeError, ~r/#{entry.name}/, fn ->
        Release.refuse_moves([%{entry | port: 6432}])
      end

      assert Resources.get_resource_by_name(entry.name).port == 5432
      assert Repo.aggregate(Ehos.Audit.Event, :count) == events
    end

    test "passes a list that moves nothing, and one without a database no binding names" do
      entry = bound_outside()
      unbound = %{outside() | version: 16}
      assert Release.register_resources([entry, unbound]) == :ok

      assert ExUnit.CaptureIO.capture_io(fn ->
               assert Release.refuse_moves([%{entry | version: 18}]) == :ok
             end) ==
               "The chart's data resources move no database that a resource binding names.\n"
    end
  end

  defp outside do
    %{
      name: "ext-#{System.unique_integer([:positive])}",
      kind: "postgres",
      provider: "external",
      version: 17,
      host: "billing-db.example.com",
      port: 5432,
      database: "apps",
      session_connections: 0
    }
  end

  # A database outside the installation, registered and named by a resource binding.
  defp bound_outside do
    entry = outside()
    assert Release.register_resources([entry]) == :ok

    default_binding_fixture(
      environment_fixture(%{type: "production"}),
      Resources.get_resource_by_name(entry.name)
    )

    entry
  end

  test "registers nothing when the chart lists nothing" do
    assert Release.register_resources([]) == :ok
    assert Resources.list_resources() == []
  end
end
