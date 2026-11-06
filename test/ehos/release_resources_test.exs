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

  test "registers nothing when the chart lists nothing" do
    # The test suite's own: config/runtime.exs read no EHOS_DATA_RESOURCES.
    assert Release.register_resources() == :ok
    assert Resources.list_resources() == []
  end
end
