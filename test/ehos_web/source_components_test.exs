defmodule EhosWeb.SourceComponentsTest do
  # A build in one line where a table has no room for its provenance (#1210): what GitHub's token
  # named, linked to the build's row; the title its run stated as the link's title.
  use ExUnit.Case, async: true

  import Phoenix.Component, only: [sigil_H: 2]
  import Phoenix.LiveViewTest

  alias EhosWeb.SourceComponents

  @commit String.duplicate("c", 40)

  defp link(stated) do
    assigns = %{
      build: %{
        id: "0b6f1c1e-0000-4000-8000-000000000001",
        run_id: 7,
        ref: "refs/pull/3/merge",
        commit: @commit,
        stated: stated
      }
    }

    ~H"""
    <SourceComponents.build_link id="build" build={@build} application="ledger" />
    """
    |> rendered_to_string()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("#build")
  end

  test "names the pull request and the commit, and links to the build's row" do
    link = link(%{})

    assert LazyHTML.text(link) =~ "pull request #3 · cccccccccccc"

    assert LazyHTML.attribute(link, "href") == [
             "/applications/ledger?tab=builds&ref=refs%2Fpull%2F3%2Fmerge" <>
               "#build-0b6f1c1e-0000-4000-8000-000000000001"
           ]
  end

  test "takes the commit's stated title, or else its pull request's" do
    assert LazyHTML.attribute(link(%{"title" => "Lend a book"}), "title") == ["Lend a book"]

    assert LazyHTML.attribute(link(%{"pull_request" => %{"title" => "Lend longer"}}), "title") ==
             ["Lend longer"]
  end
end
