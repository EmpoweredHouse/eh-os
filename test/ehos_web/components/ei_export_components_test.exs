defmodule EhosWeb.EiExportComponentsTest do
  # D-EI: the review compares the candidate's export document with the one of the deployment that
  # was current in production at the request, which may no longer be the current one.
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias EhosWeb.EiExportComponents

  # The card links to the documentation of the version that runs.
  setup {Ehos.SettingsStubs, :real}

  test "says that production's refused document is the one of the deployment current at the request" do
    export = %{
      from: %{state: "paused", reasons: ["a reason"]},
      to: %{state: "exported", reasons: []},
      description: %{from: false, to: true},
      views: []
    }

    assert texts(unchanged(export), "#review-from-paused") == [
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

    assert texts(unchanged(export), "#review-paused") == [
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
      |> unchanged()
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

  test "says in the card, too, what holds for the whole export" do
    said = rendered(%{export([view([value()])]) | description: %{from: false, to: true}})

    assert [_starts] = texts(said, "#review-description")
    assert rendered(export([])) |> LazyHTML.to_tree() == []
  end

  test "counts the views that start and stop leaving and that change" do
    said = fn changes ->
      [said] =
        for(change <- changes, do: %{view([]) | change: change})
        |> review()
        |> texts("#review > div > div > p")

      said
    end

    assert said.(["starts"]) =~ "If you approve, 1 view starts to leave. EHOS"
    assert said.(["stops", "stops"]) =~ "If you approve, 2 views stop leaving. EHOS"

    assert said.(["changes", "starts", "starts"]) =~
             "If you approve, 2 views start to leave and 1 view changes. EHOS"

    assert said.(["changes", "starts", "stops", "changes"]) =~
             "If you approve, 1 view starts to leave, 1 view stops leaving and 2 views change. EHOS"
  end

  test "gives each view its name in the code, and opens its read model, its contract and its values" do
    view = %{view([value()]) | view: "ledger_entries"}
    said = review([view])

    assert [row] = texts(said, "#review-views-0 > tr:first-child")
    assert row =~ "Entries ledger_entries nothing Changes 1 changes"

    assert texts(said, "#review-views > thead th") ==
             ["View, name in the code", "To check", "If you approve", "Values"]

    assert [detail] = texts(said, "#review-views-0-detail [data-view=ledger_entries] > p")

    assert detail ==
             "In the code, this view is the read model entries of the contract ledger.entries."
  end

  test "gives each value its label, its field in the code and how it leaves before and after" do
    said =
      shown([
        %{value() | label: nil},
        %{value() | field: "lines", path: ["amount"], label: "Lines", from: nil, to: "plain"}
      ])

    assert texts(said, "#review-views-0-values th") == [
             "Value",
             "In the code",
             "Now",
             "If you approve",
             "Note"
           ]

    assert texts(said, ".ei-export-field") == [
             "no label account_id pseudonym Does not leave",
             "Lines lines.amount Does not leave As it is"
           ]
  end

  test "says how a value leaves, and not how it left, of a view that starts to leave" do
    starts = %{value() | change: "starts", from: nil, to: "pseudonym"}
    said = review([%{view([starts, %{starts | field: "city"}]) | change: "starts"}])

    assert texts(said, "#review-views-0-values th") == ["Value", "In the code", "Leaves", "Note"]
    assert texts(said, "[data-field=city]") == ["Account city pseudonym"]
    assert [row] = texts(said, "#review-views-0 > tr:first-child")
    assert row =~ "Starts to leave 2 values 2 as pseudonyms"
  end

  # The tab Empowered Intelligence, where no approval waits.
  test "says of views that leave now how they do, and sets nothing apart" do
    leaves = %{value() | change: "starts", from: nil, to: "plain", personal: true, widens: true}

    said =
      (&EiExportComponents.ei_export_views/1)
      |> render_component(
        id: "leaves",
        views: [%{view([leaves]) | change: "starts", document: %{from: false, to: true}}]
      )
      |> LazyHTML.from_fragment()

    assert [row] = texts(said, "#leaves-0 > tr:first-child")
    assert row == "Entries entries 1 personal value As rows Also as documents 1 value"
    assert texts(said, "[data-widens=true]") == []

    assert texts(said, "#leaves-head th") == [
             "View, name in the code",
             "To check",
             "Leaves",
             "Values"
           ]
  end

  test "says of a view that is also read as documents, and only then, that it is" do
    document = fn change, from, to ->
      [%{view([]) | change: change, document: %{from: from, to: to}}]
      |> review()
      |> texts("[data-mark=document]")
    end

    assert document.("starts", false, true) == ["Also as documents"]
    assert document.("changes", false, true) == ["Starts to be read as documents"]
    assert document.("changes", true, false) == ["Stops being read as documents"]
    assert document.("changes", true, true) == []
    assert document.("stops", true, false) == ["Also stops being read as documents"]
    assert document.("stops", false, false) == []
  end

  test "says of a view that stops with its values that a recipient keeps what it read" do
    said =
      review([%{view([value(), %{value() | field: "note", from: "plain"}]) | change: "stops"}])

    assert texts(said, "#review-views-0-detail p:last-of-type") == [
             "If you approve, no value of it leaves. A recipient keeps what it read before."
           ]

    assert texts(said, "#review-views-0 > tr:first-child > td:last-child") == [
             "all stop 1 left as a pseudonym"
           ]

    assert texts(said, "#review-views-0-values .ei-export-field") == [
             "Account account_id pseudonym Does not leave",
             "Account note As it is Does not leave"
           ]
  end

  # The marks are the contract's: "nothing" would say that EHOS knows what the values hold, and so
  # would one marked value that stands for the rest.
  test "counts the values that start to leave as they are with no mark, and says nothing only where none does" do
    checks = fn change, fields ->
      [%{view(fields) | change: change}]
      |> review()
      |> texts("#review-views-0 > tr:first-child > td:nth-child(2)")
    end

    salary = %{value() | field: "salary", change: "starts", from: nil, to: "plain"}
    note = %{salary | field: "note", free_text: true}

    assert checks.("starts", [salary]) == ["1 value with no mark"]

    assert checks.("starts", [salary, %{salary | field: "birth_date"}, note]) == [
             "1 text that a person writes 2 values with no mark"
           ]

    assert checks.("starts", [note]) == ["1 text that a person writes"]

    # A pseudonym is in the count of "Values": "9 with no mark" and "2 as pseudonyms" add up.
    pseudonym = %{salary | field: "account_id", to: "pseudonym"}
    assert checks.("starts", [salary, pseudonym]) == ["1 value with no mark"]
    assert checks.("starts", [pseudonym]) == ["nothing"]
    assert checks.("changes", [value(), salary]) == ["1 value with no mark"]
    assert checks.("changes", [value()]) == ["nothing"]

    assert checks.("changes", [%{value() | change: "exit", from: "plain", to: "pseudonym"}]) == [
             "nothing"
           ]

    assert checks.("stops", []) == ["nothing"]

    assert [explained] = [view([salary])] |> review() |> texts("#review-explained")
    assert explained =~ "EHOS marks only what the contracts say of a value."
  end

  test "counts a value that another takes the place of one time, and asks to check the new one" do
    stops = %{value() | field: "level", from: "plain"}
    starts = %{stops | change: "starts", from: nil, to: "plain"}
    said = shown([stops, starts, %{stops | field: "city"}])

    assert texts(said, "#review-views-0 > tr:first-child > td:nth-child(4)") == ["2 change"]

    assert texts(said, "#review-views-0 > tr:first-child > td:nth-child(2)") == [
             "1 other value under the same name"
           ]

    assert texts(shown([stops, starts]), "#review-views-0 > tr:first-child > td:nth-child(4)") ==
             ["1 changes"]
  end

  # "To check" does not count a pseudonym, so "Values" must, also in a view that left before.
  test "counts the values that leave as pseudonyms after the approval in each view" do
    values = fn fields ->
      texts(shown(fields), "#review-views-0 > tr:first-child > td:nth-child(4)")
    end

    pseudonym = %{value() | field: "member_id", change: "starts", from: nil, to: "pseudonym"}
    plain = %{pseudonym | field: "city", to: "plain"}

    assert values.([pseudonym]) == ["1 changes 1 as a pseudonym"]

    assert values.([pseudonym, %{pseudonym | field: "team_id"}, plain]) == [
             "3 change 2 as pseudonyms"
           ]

    assert values.([%{value() | change: "exit", from: "plain", to: "pseudonym"}]) == [
             "1 changes 1 as a pseudonym"
           ]

    assert values.([%{value() | from: "pseudonym"}]) == ["1 changes"]
  end

  test "counts what the approver must check, and sets apart what widens authority" do
    leaves = %{value() | change: "starts", from: nil, to: "plain"}

    said =
      shown([
        %{leaves | personal: true, free_text: true, widens: true},
        %{leaves | field: "note", free_text: true},
        %{value() | field: "member", change: "exit", to: "plain", widens: true},
        %{leaves | field: "device", untyped_id: true},
        %{leaves | field: "machine", to: "pseudonym", untyped_id: true}
      ])

    assert texts(said, "[data-check]") == [
             "1 personal value",
             "1 no longer a pseudonym",
             "2 texts that a person writes",
             "1 identifier that can name a person"
           ]

    assert texts(said, "[data-check][data-widens=true]") == [
             "1 personal value",
             "1 no longer a pseudonym"
           ]
  end

  test "asks to check a personal field that leaves as before without setting it apart" do
    marked = %{value() | change: "personal", from: "plain", to: "plain", personal: true}
    said = shown([marked])

    assert texts(said, "[data-check=personal][data-widens=false]") == ["1 personal value"]
    assert texts(said, "[data-mark]") == ["The contract now marks this field personal."]

    unmarked = shown([%{marked | personal: false}])
    assert texts(unmarked, "[data-check][data-widens=false]") == ["1 no longer marked personal"]
    assert texts(unmarked, "[data-mark]") == ["The contract no longer marks this field personal."]
  end

  test "says of a value and of the one that took its place that they are two, and of no other" do
    stops = %{value() | field: "reason", label: "Reason", from: "plain"}
    starts = %{stops | change: "starts", from: nil, to: "plain"}
    note = %{starts | field: "note", label: "Note"}
    inside = %{starts | path: ["code"]}
    gone = %{stops | path: ["text"]}

    said = shown([stops, starts, inside, gone, note])

    assert texts(said, ".ei-export-field") == [
             "Reason reason As it is Does not leave Another value takes its place, under the " <>
               "same name.",
             "Reason reason Does not leave As it is It is another value than before, under the " <>
               "same name.",
             "Reason reason.code Does not leave As it is",
             "Reason reason.text As it is Does not leave",
             "Note note Does not leave As it is"
           ]
  end

  test "says of a view and of the one that took its place that they are two, and of no other" do
    stops = %{view([]) | view: "orders", label: "Orders", change: "stops"}
    starts = %{stops | change: "starts"}

    said =
      review([stops, starts, %{starts | view: "returns"}, %{stops | view: "visits"}])

    row = fn at -> texts(said, "#review-views-#{at} > tr:first-child") end

    assert row.(0) == [
             "Orders orders nothing Stops leaving Another read model takes its place, under the " <>
               "same name. all stop"
           ]

    assert row.(1) == [
             "Orders orders nothing Starts to leave It is another read model than before, under " <>
               "the same name."
           ]

    assert row.(2) == ["Orders returns nothing Starts to leave"]
    assert row.(3) == ["Orders visits nothing Stops leaving all stop"]
  end

  test "says of a value that was a pseudonym that a recipient can now see what it names" do
    assert texts(shown([exits()]), ".ei-export-field") == [
             "Account account_id pseudonym As it is Until now, recipients knew it as a pseudonym. " <>
               "If you approve, a recipient can see whom or what it names."
           ]
  end

  # The approver reads that the value starts to leave from here, and not only that it is revealed.
  test "says of a value that was a pseudonym elsewhere that it does not leave from here now" do
    exits = %{exits() | elsewhere: true}

    known =
      "From another view, field or deployment, recipients know it as a pseudonym. If you approve, " <>
        "a recipient can see whom or what it names."

    assert texts(shown([exits]), ".ei-export-field") == [
             "Account account_id Does not leave As it is " <> known
           ]

    # Nothing of a view that starts leaves now, so its table has no such column.
    assert [%{view([exits]) | change: "starts"}] |> review() |> texts(".ei-export-field") == [
             "Account account_id As it is " <> known
           ]
  end

  test "says of a value that was a pseudonym elsewhere that it took another's place" do
    stops = %{value() | from: "plain"}
    said = shown([stops, %{exits() | elsewhere: true}])

    assert texts(said, "[data-check]") == [
             "1 no longer a pseudonym",
             "1 other value under the same name"
           ]

    assert [_place_taken, _replaced, _no_pseudonym] = texts(said, "[data-mark]")

    assert texts(said, ".ei-export-field") == [
             "Account account_id As it is Does not leave Another value takes its place, under the " <>
               "same name.",
             "Account account_id Does not leave As it is It is another value than before, under the " <>
               "same name. From another view, field or deployment, recipients know it as a " <>
               "pseudonym. If you approve, a recipient can see whom or what it names."
           ]
  end

  # Whoever learns whose pseudonym it was knows the person in the rows of each other application too.
  test "says that a person of EHOS whose pseudonym leaves as it is can be known in every application" do
    exits = %{exits() | pseudonym: %{from: "ehos.person", to: nil}}
    known = &texts(shown([&1]), "[data-mark=no-pseudonym]")

    seen =
      " If you approve, a recipient can see who the person is, also in what other applications let " <>
        "out."

    assert known.(exits) == [
             "Until now, recipients knew it as the pseudonym of a person who signs in through EHOS." <>
               seen
           ]

    assert known.(%{exits | elsewhere: true}) == [
             "From another view, field or deployment, recipients know it as the pseudonym of a " <>
               "person who signs in through EHOS." <> seen
           ]

    assert texts(shown([exits]), "[data-mark=ehos-person]") == [
             "The pseudonym of a person who signs in through EHOS is the same in every " <>
               "application. So a recipient can join what the applications let out about that " <>
               "person."
           ]

    assert texts(shown([exits()]), "[data-mark=ehos-person]") == []
  end

  test "says which value leaves as the pseudonym of a person of EHOS, and what a recipient can join by it" do
    stops = %{value() | pseudonym: %{from: "account", to: nil}}
    starts = %{stops | change: "starts", from: nil, to: "pseudonym"}
    moved = shown([stops, %{starts | pseudonym: %{from: nil, to: "ehos.person"}}])

    assert texts(moved, ".ei-export-field [data-mark=ehos-person]") == [
             "It is the pseudonym of a person who signs in through EHOS."
           ]

    assert texts(moved, "[data-mark=ehos-person]") |> List.last() ==
             "The pseudonym of a person who signs in through EHOS is the same in every " <>
               "application. So a recipient can join what the applications let out about that " <>
               "person."

    own = shown([stops, %{starts | pseudonym: %{from: nil, to: "account"}}])
    assert texts(own, "[data-mark=ehos-person]") == []

    # One that stops is no reason to say it.
    gone = shown([%{stops | pseudonym: %{from: "ehos.person", to: nil}}])
    assert texts(gone, "[data-mark=ehos-person]") == []
  end

  test "marks nothing of a value once it stops leaving" do
    said = shown([%{value() | personal: true, free_text: true, untyped_id: true}])

    assert texts(said, "[data-field=account_id]") == [
             "Account account_id pseudonym Does not leave"
           ]

    assert texts(said, "[data-mark], [data-check]") == []
  end

  defp value do
    %{
      field: "account_id",
      path: [],
      label: "Account",
      change: "stops",
      from: "pseudonym",
      to: nil,
      pseudonym: %{from: "account", to: nil},
      elsewhere: false,
      personal: false,
      free_text: false,
      untyped_id: false,
      widens: false
    }
  end

  # One that was a pseudonym for recipients and leaves as it is.
  defp exits, do: %{value() | change: "exit", to: "plain", widens: true}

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

  defp review(views), do: rendered(export(views))

  defp export(views) do
    %{
      from: %{state: "exported", reasons: []},
      to: %{state: "exported", reasons: []},
      description: %{from: true, to: true},
      views: views
    }
  end

  defp rendered(export), do: drawn(&EiExportComponents.ei_export_changes/1, export)
  defp unchanged(export), do: drawn(&EiExportComponents.ei_export_unchanged/1, export)

  defp drawn(component, export) do
    component
    |> render_component(export: export, environment: "production", id: "review")
    |> LazyHTML.from_fragment()
  end

  defp texts(html, selector) do
    for node <- LazyHTML.query(html, selector),
        do: node |> LazyHTML.text() |> String.split() |> Enum.join(" ")
  end
end
