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
      description: %{from: false, to: true},
      views: []
    }

    assert texts(rendered(export), "#review-from-paused") == [
             "EHOS refused the export document of the deployment that was current in " <>
               "production at the request. No view and no business description of the application " <>
               "left production then."
           ]
  end

  # The role's catalog still names a paused application, so the text does not say that nothing leaves.
  test "says what a recipient still sees of an application whose document EHOS refused" do
    export = %{
      from: nil,
      to: %{state: "paused", reasons: ["a reason"]},
      description: %{from: false, to: false},
      views: []
    }

    assert texts(rendered(export), "#review-paused") == [
             "EHOS refused the export document of the candidate. If you approve the promotion, no " <>
               "view and no business description of the application leaves production. " <>
               "Recipients see that the export is paused, but not the reasons. The reasons: a reason"
           ]
  end

  # The approver consents to it with the first view: it tells the business of the whole application.
  test "says that the business description starts or stops leaving, and nothing when it leaves as before" do
    description = fn from, to ->
      %{
        from: %{state: "exported", reasons: []},
        to: %{state: "exported", reasons: []},
        description: %{from: from, to: to},
        views: []
      }
      |> rendered()
      |> texts("#review-description")
    end

    assert description.(false, true) == [
             "The business description of the whole application also starts to leave, with each " <>
               "earlier change of it that EHOS recorded."
           ]

    assert description.(true, false) == [
             "The business description of the application also stops leaving."
           ]

    assert description.(true, true) == []
    assert description.(false, false) == []
  end

  test "says of a value that took another's place that it is not the one before, and of no other" do
    stops = %{value() | field: "reason", label: "Reason", from: "plain"}
    starts = %{stops | change: "starts", from: nil, to: "plain"}
    note = %{starts | field: "note", label: "Note"}
    inside = %{starts | path: ["code"]}

    said = shown([stops, starts, inside, note])

    assert texts(said, ".ei-export-field[data-field=reason]") == [
             "Reason reason stops leaving.",
             "Reason reason starts to leave as it is. It is another value than before, under the " <>
               "same name.",
             "Reason reason.code starts to leave as it is."
           ]

    assert texts(said, ".ei-export-field[data-field=note]") == [
             "Note note starts to leave as it is."
           ]
  end

  test "says of a view that took another's place that it is another read model, and of no other" do
    orders = %{view([]) | view: "orders", label: "Orders"}
    stops = %{orders | change: "stops"}
    starts = %{orders | change: "starts"}
    returns = %{starts | view: "returns", label: "Returns"}

    said = review([stops, starts, returns])

    assert texts(said, ".ei-export-view[data-view=orders]") == [
             "Orders orders Stops leaving.",
             "Orders orders It is another read model than before, under the same name. Starts to " <>
               "leave, with these values:"
           ]

    assert texts(said, ".ei-export-view[data-view=returns]") == [
             "Returns returns Starts to leave, with these values:"
           ]
  end

  test "marks no identifier with no referent once it stops leaving" do
    marked = %{value() | personal: true, free_text: true, untyped_id: true}
    shown = shown([marked])

    assert shown |> LazyHTML.query("[data-field=account_id]") |> LazyHTML.text() =~
             "stops leaving."

    assert shown |> LazyHTML.query("[data-mark]") |> LazyHTML.to_tree() == []
  end

  defp value do
    %{
      field: "account_id",
      path: [],
      label: "Account",
      change: "stops",
      from: "pseudonym",
      to: nil,
      personal: false,
      free_text: false,
      untyped_id: false,
      widens: false
    }
  end

  # The review of a view on both sides whose values `fields` change.
  defp shown(fields), do: review([view(fields)])

  defp view(fields) do
    %{
      view: "entries",
      label: "Entries",
      contract: "ledger.entries",
      read_model: "entries",
      change: "changes",
      document: %{from: false, to: false},
      fields: fields
    }
  end

  defp review(views) do
    rendered(%{
      from: %{state: "exported", reasons: []},
      to: %{state: "exported", reasons: []},
      description: %{from: true, to: true},
      views: views
    })
  end

  defp rendered(export) do
    (&EiExportComponents.ei_export_changes/1)
    |> render_component(export: export, environment: "production", id: "review")
    |> LazyHTML.from_fragment()
  end

  defp texts(html, selector) do
    for node <- LazyHTML.query(html, selector),
        do: node |> LazyHTML.text() |> String.split() |> Enum.join(" ")
  end
end
