defmodule Ehos.ReleaseResourcesTest do
  # D-54: bin/migrate registers the data resources the chart lists, from the governance role's
  # configuration, after the migrations.
  use Ehos.DataCase, async: false

  alias Ehos.Release
  alias Ehos.Resources

  @moduletag evidence: "D-54"

  setup do
    previous = Application.get_env(:ehos, Ehos.Resources)
    on_exit(fn -> restore(previous) end)
  end

  defp restore(nil), do: Application.delete_env(:ehos, Ehos.Resources)
  defp restore(previous), do: Application.put_env(:ehos, Ehos.Resources, previous)

  test "registers the chart's list" do
    Application.put_env(:ehos, Ehos.Resources,
      entries: [%{name: "shared", kind: "postgres", provider: "cloudnativepg", version: 18}]
    )

    assert Release.register_resources() == :ok
    assert Resources.get_resource_by_name("shared").version == 18
  end

  test "registers nothing when the chart lists nothing" do
    Application.delete_env(:ehos, Ehos.Resources)

    assert Release.register_resources() == :ok
    assert Resources.list_resources() == []
  end
end
