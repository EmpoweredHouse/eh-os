defmodule EhosWeb.CopyComponentsTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias EhosWeb.CopyComponents

  test "a copy button holds its sign of a copy, hidden until the hook shows it" do
    html =
      render_component(&CopyComponents.copy_button/1,
        id: "copy-record",
        value: "203.0.113.7",
        label: "the record"
      )

    document = LazyHTML.from_fragment(html)

    assert document |> LazyHTML.query("#copy-record[data-value='203.0.113.7']") |> Enum.count() ==
             1

    assert document
           |> LazyHTML.query("#copy-record [data-copy=idle]:not([hidden])")
           |> Enum.count() ==
             1

    assert document
           |> LazyHTML.query("#copy-record [data-copy=done][hidden]")
           |> LazyHTML.text()
           |> String.trim() ==
             "Copied"
  end

  test "a copy button with words shows them, and the same sign of a copy" do
    html =
      render_component(&CopyComponents.copy_button/1,
        id: "copy-report",
        value: "a.b.c",
        label: "the signed report",
        inner_block: [
          %{__slot__: :inner_block, inner_block: fn _, _ -> "Copy the signed report" end}
        ]
      )

    document = LazyHTML.from_fragment(html)

    assert document |> LazyHTML.query("#copy-report [data-copy=idle]") |> LazyHTML.text() =~
             "Copy the signed report"

    assert document
           |> LazyHTML.query("#copy-report [data-copy=done][hidden]")
           |> LazyHTML.text()
           |> String.trim() ==
             "Copied"
  end
end
