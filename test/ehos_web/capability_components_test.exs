defmodule EhosWeb.CapabilityComponentsTest do
  # #177: how a capability is shown wherever a role that holds it is reviewed or bound.
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias EhosWeb.CapabilityComponents

  defp query(html, selector), do: html |> LazyHTML.from_fragment() |> LazyHTML.query(selector)

  test "a capability nothing describes is shown by its name" do
    html = render_component(&CapabilityComponents.capability/1, name: "ledger.gone")

    assert html |> query(~s([data-capability="ledger.gone"])) |> LazyHTML.text() =~ "ledger.gone"
    assert html |> query(".capability-kind") |> Enum.empty?()
  end

  test "a capability is shown by its label and its kind, with its name" do
    described = %{name: "ledger.entries", label: "List the entries", kind: :query}

    html =
      render_component(&CapabilityComponents.capability/1,
        name: "ledger.entries",
        described: described
      )

    assert html |> query(~s(.capability-kind[data-kind="query"])) |> Enum.count() == 1
    assert html |> query(".capability") |> LazyHTML.text() =~ "List the entries"
  end
end
