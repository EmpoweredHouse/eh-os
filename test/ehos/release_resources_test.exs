defmodule Ehos.ReleaseResourcesTest do
  # D-54: bin/migrate registers the data resources the chart lists, from the governance role's
  # configuration, after the migrations.
  use Ehos.DataCase, async: true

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

  test "registers nothing when the chart lists nothing" do
    assert Release.register_resources([]) == :ok
    assert Resources.list_resources() == []
  end
end
