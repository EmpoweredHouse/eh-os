defmodule EhosWeb.EiExportComponentsTest do
  # D-EI: the review compares the candidate's export document with the one of the deployment that
  # was current in production at the request, which may no longer be the current one.
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias EhosWeb.EiExportComponents

  test "says that production's refused document is the one of the deployment current at the request" do
    export = %{
      from: %{state: "paused", reasons: ["a reason"]},
      to: %{state: "exported", reasons: []},
      views: []
    }

    changes = &EiExportComponents.ei_export_changes/1

    paused =
      changes
      |> render_component(export: export, environment: "production", id: "review")
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("#review-from-paused")
      |> LazyHTML.text()
      |> String.split()
      |> Enum.join(" ")

    assert paused ==
             "EHOS refused the export document of the deployment that was current in " <>
               "production at the request. No view of the application left production then."
  end
end
