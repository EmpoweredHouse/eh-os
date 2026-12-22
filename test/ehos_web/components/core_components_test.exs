defmodule EhosWeb.CoreComponentsTest do
  # `<.table>`'s placeholder rows stand in place of its rows while it loads, never beside them; a
  # `<.button>`'s variant and class make its class together.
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

  describe "ago/2" do
    test "says minutes, hours and days, and from 30 days the date" do
      now = ~U[2026-12-22 12:00:00Z]

      assert CoreComponents.ago(~U[2026-12-22 11:59:30Z], now) == "just now"
      assert CoreComponents.ago(~U[2026-12-22 11:15:00Z], now) == "45m ago"
      assert CoreComponents.ago(~U[2026-12-22 09:00:00Z], now) == "3h ago"
      assert CoreComponents.ago(~U[2026-12-21 11:00:00Z], now) == "1d ago"
      assert CoreComponents.ago(~U[2026-11-22 12:00:01Z], now) == "29d ago"
      assert CoreComponents.ago(~U[2026-11-22 12:00:00Z], now) == "2026-11-22"
    end

    test "says just now of a time a little ahead of the clock" do
      assert CoreComponents.ago(~U[2026-12-22 12:00:05Z], ~U[2026-12-22 12:00:00Z]) == "just now"
    end
  end

  test "a time ago keeps the time in full in its tooltip and its datetime" do
    assigns = %{}

    time =
      ~H"""
      <CoreComponents.time_ago at={~U[2026-12-21 09:53:00Z]} now={~U[2026-12-22 12:00:00Z]} />
      """
      |> rendered_to_string()
      |> LazyHTML.from_fragment()
      |> LazyHTML.query("time")

    assert LazyHTML.text(time) |> String.trim() == "1d ago"
    assert LazyHTML.attribute(time, "title") == ["2026-12-21 09:53 UTC"]
    assert LazyHTML.attribute(time, "datetime") == ["2026-12-21T09:53:00Z"]
  end

  test "an actions menu opens its items in a popover named after its button" do
    assigns = %{}

    document =
      ~H"""
      <CoreComponents.actions_menu id="actions-one">
        <button type="button" id="withdraw">Withdraw</button>
      </CoreComponents.actions_menu>
      """
      |> rendered_to_string()
      |> LazyHTML.from_fragment()

    assert document |> LazyHTML.query("#actions-one") |> LazyHTML.attribute("popovertarget") ==
             ["actions-one-menu"]

    assert document |> LazyHTML.query("#actions-one-menu[popover] #withdraw") |> Enum.count() == 1
  end
end
