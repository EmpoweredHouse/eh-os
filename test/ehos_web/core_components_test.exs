defmodule EhosWeb.CoreComponentsTest do
  # `<.table>`'s placeholder rows stand in place of its rows while it loads, never beside them.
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
end
