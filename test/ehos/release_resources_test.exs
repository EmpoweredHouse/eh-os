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

    assert_raise RuntimeError, ~r/the database of #{name}, which resource bindings name/, fn ->
      Release.register_resources([%{entry | host: "billing-db2.example.com"}])
    end
  end

  test "registers nothing when the chart lists nothing" do
    assert Release.register_resources([]) == :ok
    assert Resources.list_resources() == []
  end
end
