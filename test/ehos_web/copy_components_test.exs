defmodule EhosWeb.CopyComponentsTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias EhosWeb.CopyComponents

  test "a copy button holds its sign of a copy, unseen until the hook shows it" do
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
           |> LazyHTML.query("#copy-record [data-copy=idle]:not(.invisible)")
           |> Enum.count() ==
             1

    # An icon alone turns into a check mark; the status beside it says "Copied" to a screen reader.
    assert document
           |> LazyHTML.query("#copy-record [data-copy=done].invisible .hero-check")
           |> Enum.count() == 1

    assert document
           |> LazyHTML.query("#copy-record-copied[role=status][phx-update=ignore]")
           |> Enum.count() == 1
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
           |> LazyHTML.query("#copy-report [data-copy=done].invisible")
           |> LazyHTML.text()
           |> String.trim() ==
             "Copied"
  end

  test "a download button holds the file for its hook, and links to nothing" do
    html =
      render_component(&CopyComponents.download_button/1,
        id: "download-key",
        value: ~s({"kid":"a"}),
        file: "key.json",
        type: "application/json",
        inner_block: [%{__slot__: :inner_block, inner_block: fn _, _ -> "Download" end}]
      )

    document = LazyHTML.from_fragment(html)
    button = LazyHTML.query(document, "button#download-key[type=button]")

    assert for(name <- ["data-value", "data-file", "data-type"], do: attribute(button, name)) ==
             [~s({"kid":"a"}), "key.json", "application/json"]

    assert attribute(button, "phx-hook") =~ "Download"
    assert LazyHTML.text(button) =~ "Download"
    assert document |> LazyHTML.query("a, [href]") |> Enum.count() == 0
  end

  defp attribute(element, name), do: element |> LazyHTML.attribute(name) |> List.first()
end
