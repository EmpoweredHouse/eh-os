defmodule EhosWeb.CoreComponentsTest do
  # `<.table>`'s placeholder rows stand in place of its rows while it loads, never beside them; a
  # `<.button>`'s variant and class make its class together; the frame of an object and the table
  # card draw what docs/DESIGN.md, "The console's layout", says.
  use ExUnit.Case, async: true

  import Phoenix.Component, only: [sigil_H: 2]
  import Phoenix.LiveViewTest

  alias EhosWeb.CoreComponents

  defp table(loading) do
    assigns = %{loading: loading}

    ~H"""
    <CoreComponents.table id="things" rows={[%{name: "one"}]} loading={@loading}>
      <:col :let={thing} label="Name">{thing.name}</:col>
    </CoreComponents.table>
    """
    |> rendered_to_string()
    |> LazyHTML.from_fragment()
  end

  defp shown?(document, selector),
    do: document |> LazyHTML.query("#{selector}:not(.hidden)") |> Enum.any?()

  test "while loading, shows the placeholder rows and hides the rows it already has" do
    document = table(true)

    assert shown?(document, "#things_loading")
    assert document |> LazyHTML.query("#things.hidden") |> Enum.any?()
  end

  test "once loaded, shows its rows and no placeholder" do
    document = table(false)

    assert shown?(document, "#things")
    assert document |> LazyHTML.query("#things_loading") |> Enum.empty?()
  end

  defp detail_table(attrs) do
    assigns = Map.merge(%{loading: false, row_id: &"things-#{&1.name}", row_link: nil}, attrs)

    ~H"""
    <CoreComponents.table
      id="things"
      rows={[%{name: "one"}]}
      row_id={@row_id}
      row_link={@row_link}
      loading={@loading}
    >
      <:col :let={thing} label="Name">{thing.name}</:col>
      <:detail :let={thing}>The detail of {thing.name}</:detail>
    </CoreComponents.table>
    """
    |> rendered_to_string()
    |> LazyHTML.from_fragment()
  end

  # #1209: a row's detail is a row of its own under it, the table's width, hidden until opened.
  test "a table with :detail puts each row and its detail in a body of their own" do
    document = detail_table(%{})

    assert document
           |> LazyHTML.query(
             ~s(table#things > tbody#things-one > tr#things-one-detail[hidden] > td[colspan="1"])
           )
           |> Enum.any?()
  end

  # A row's id may hold a dot, which a `#id` selector would read as a class.
  test "a detail toggle names its rows by their whole id" do
    assigns = %{}

    click =
      ~H"""
      <CoreComponents.detail_toggle for="version-v1.alpha">3 roles</CoreComponents.detail_toggle>
      """
      |> rendered_to_string()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("button")
      |> LazyHTML.attribute("phx-click")
      |> hd()

    assert click =~ ~s([id=\\"version-v1.alpha-detail\\"])
    assert click =~ ~s([id=\\"version-v1.alpha-toggle\\"])
    refute click =~ "#version-v1.alpha"
  end

  # Placeholder rows in a stream's table would stay once it loaded, and a row with no id has no
  # detail to open: refused rather than drawn wrong.
  test "a table with :detail refuses loading, row_link and rows without ids" do
    assert_raise ArgumentError, ~r/loading/, fn -> detail_table(%{loading: true}) end

    assert_raise ArgumentError, ~r/row_link/, fn ->
      detail_table(%{row_link: fn _ -> nil end})
    end

    assert_raise ArgumentError, ~r/row_id/, fn -> detail_table(%{row_id: nil}) end
  end

  defp linked_table(row_id, row_label \\ &"Thing #{&1.name}") do
    assigns = %{row_id: row_id, row_label: row_label}

    ~H"""
    <CoreComponents.table
      id="things"
      rows={[%{name: "one", to: "/things/one"}, %{name: "two", to: nil}]}
      row_id={@row_id}
      row_link={&(&1.to && {:navigate, &1.to})}
      row_label={@row_label}
    >
      <:col :let={thing} label="Name">{thing.name}</:col>
    </CoreComponents.table>
    """
    |> rendered_to_string()
    |> LazyHTML.from_fragment()
  end

  # docs/DESIGN.md, "Lists": a row of a list opens its object, with no "Open" link of its own.
  test "a row with a link covers the row with it, named by its label" do
    document = linked_table(&"things-#{&1.name}")

    [link] =
      document
      |> LazyHTML.query(
        ~s(tr#things-one.row-opens a#things-one-open[href="/things/one"][data-row-link])
      )
      |> Enum.to_list()

    assert link |> LazyHTML.query(".sr-only") |> LazyHTML.text() == "Thing one"
  end

  test "a row that opens nothing has no link and is not drawn as one" do
    document = linked_table(&"things-#{&1.name}")

    assert document |> LazyHTML.query("tr#things-two:not(.row-opens)") |> Enum.any?()
    assert document |> LazyHTML.query("#things-two a") |> Enum.empty?()
  end

  test "a table with row_link refuses rows without ids or labels" do
    assert_raise ArgumentError, ~r/row_id/, fn -> linked_table(nil) end
    assert_raise ArgumentError, ~r/row_label/, fn -> linked_table(&"things-#{&1.name}", nil) end
  end

  defp button_class(attrs) do
    assigns = %{attrs: attrs}

    ~H"""
    <CoreComponents.button {@attrs}>Go</CoreComponents.button>
    """
    |> rendered_to_string()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("button")
    |> LazyHTML.attribute("class")
    |> List.first()
    |> String.split()
  end

  test "a button is secondary by default, its class whole without a variant" do
    assert button_class(%{}) == ["btn", "btn-secondary"]
    assert button_class(%{class: "btn btn-ghost btn-sm"}) == ["btn", "btn-ghost", "btn-sm"]
  end

  test "a danger button is a secondary one in the error colour, and its class adds to it" do
    classes = button_class(%{variant: "danger", class: "btn-sm"})

    assert ["btn", "btn-secondary" | _] = classes
    assert "text-error-ink" in classes
    assert "border-error-border!" in classes
    assert List.last(classes) == "btn-sm"
  end

  describe "object_header" do
    defp header(assigns) do
      ~H"""
      <CoreComponents.object_header
        title="billing"
        path={[{"Applications", "/applications"}]}
        switcher={@switcher}
      >
        <:actions><button id="archive">Archive</button></:actions>
      </CoreComponents.object_header>
      """
      |> rendered_to_string()
      |> LazyHTML.from_fragment()
    end

    test "draws the path above the title, and the actions beside it" do
      document = header(%{switcher: nil})

      assert text(document, "#object-path a[href='/applications']") == "Applications"
      assert text(document, "#object-header h1") == "billing"
      assert count(document, "#object-header #archive") == 1
      assert count(document, "#object-switcher") == 0
    end

    test "makes the title a switcher to its siblings, in sections, with a row to the full list" do
      switcher = %{
        sections: [
          {"Production",
           [%{id: "production", label: "production", to: "/p", state: "Running", variant: :live}]},
          {"Previews",
           [%{id: "pr-12", label: "pr-12", to: "/pr-12", state: "Failed", variant: :error}]}
        ],
        current: "pr-12",
        all: {"All environments", "/environments"}
      }

      document = header(%{switcher: switcher})

      assert LazyHTML.query(document, "#object-switcher [data-section]")
             |> LazyHTML.attribute("data-section") == ["Production", "Previews"]

      assert text(document, "#object-switcher-pr-12 .eh-badge-error") == "Failed"
      assert count(document, "#object-switcher-pr-12[aria-current=page]") == 1
      assert count(document, "#object-switcher-production .eh-badge-live") == 1
      assert text(document, "#object-switcher-all[href='/environments']") == "All environments"
    end
  end

  describe "object_tabs" do
    defp tabs(active) do
      assigns = %{active: active}

      ~H"""
      <CoreComponents.object_tabs
        tabs={[
          %{id: "overview", label: "Overview", to: "/applications/billing"},
          %{id: "logs", label: "Logs", to: "/applications/billing/logs"}
        ]}
        active={@active}
      />
      """
      |> rendered_to_string()
      |> LazyHTML.from_fragment()
    end

    test "draws one row of tabs and marks the one open" do
      document = tabs("logs")

      assert LazyHTML.query(document, "#object-tabs a") |> LazyHTML.attribute("id") ==
               ["object-tab-overview", "object-tab-logs"]

      assert count(document, "#object-tab-logs[aria-current=page]") == 1
      assert count(document, "#object-tab-overview[aria-current]") == 0
    end
  end

  describe "table_card" do
    defp card(attrs) do
      assigns = Map.merge(%{count: 1, search: nil, query: "", foot?: false}, attrs)

      ~H"""
      <CoreComponents.table_card
        id="secrets"
        title="Secrets"
        count={@count}
        search={@search}
        query={@query}
      >
        <:description>The secrets that billing reads in staging.</:description>
        <:actions><button id="set-secret">Set a secret</button></:actions>
        <:empty>No secrets. A secret shows here when a person sets one.</:empty>
        <:foot :if={@foot?}><a href="/secrets">Show all ({@count})</a></:foot>
        <table id="secrets-table"></table>
      </CoreComponents.table_card>
      """
      |> rendered_to_string()
      |> LazyHTML.from_fragment()
    end

    test "has a head with the title, its sentence and its actions, and the table under it" do
      document = card(%{})

      assert text(document, "#secrets .eh-card-head .eh-card-head-text h2") == "Secrets"

      assert text(document, "#secrets-explained") ==
               "The secrets that billing reads in staging."

      assert count(document, "#secrets .eh-card-head-actions #set-secret") == 1
      assert count(document, "#secrets #secrets-table") == 1
      assert count(document, "#secrets-empty") == 0
      assert count(document, "#secrets-foot") == 0
    end

    test "says why it is empty in place of the table" do
      document = card(%{count: 0})

      assert text(document, "#secrets-empty") ==
               "No secrets. A secret shows here when a person sets one."

      assert count(document, "#secrets-table") == 0
    end

    test "has a search only past 8 rows" do
      assert count(card(%{count: 8, search: "search_secrets"}), "#secrets-search") == 0

      document = card(%{count: 9, search: "search_secrets"})

      assert count(document, "#secrets-search[phx-change=search_secrets] input[name=query]") ==
               1
    end

    test "puts its search in the head, beside the actions and not in the sentence" do
      document = card(%{count: 9, search: "search_secrets"})

      assert count(document, "#secrets .eh-card-head > #secrets-search + .eh-card-head-actions") ==
               1

      assert count(document, "#secrets .eh-card-head-text #secrets-search") == 0
    end

    test "keeps its search while a query narrows the list to 8 rows or fewer" do
      document = card(%{count: 2, search: "search_secrets", query: "smtp"})

      assert document
             |> LazyHTML.query("#secrets-search input[name=query]")
             |> LazyHTML.attribute("value") == ["smtp"]
    end

    test "puts its foot under the table" do
      assert text(card(%{count: 12, foot?: true}), "#secrets-foot a") == "Show all (12)"
    end
  end

  defp text(document, selector),
    do: document |> LazyHTML.query(selector) |> LazyHTML.text() |> String.trim()

  defp count(document, selector), do: document |> LazyHTML.query(selector) |> Enum.count()
end
