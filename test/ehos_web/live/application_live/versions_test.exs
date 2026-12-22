defmodule EhosWeb.ApplicationLive.VersionsTest do
  # #2779: a production environment that runs the version an environment above it runs says so,
  # so that a newer version stands out.
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias EhosWeb.ApplicationLive.Versions

  @image "sha256:" <> String.duplicate("a", 64)
  @staging %{id: "staging-id", name: "staging"}
  @production %{id: "production-id", name: "production"}

  defp by_hand(manifest),
    do: %{
      build_id: nil,
      build: nil,
      image_digest: @image,
      manifest_digest: "sha256:" <> String.duplicate(manifest, 64),
      inserted_at: DateTime.utc_now()
    }

  defp version(staging, production) do
    overview = %{
      production: [@staging, @production],
      waiting: [],
      way: %{
        @staging.id => %{known: true, running: staging, running_by: nil, starting: nil},
        @production.id => %{known: true, running: production, running_by: nil, starting: nil}
      }
    }

    html =
      render_component(&Versions.production/1,
        application: %{name: "office"},
        overview: overview,
        review_path: & &1
      )

    html
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("#production-production td:nth-child(2)")
    |> LazyHTML.text()
    |> String.split()
    |> Enum.join(" ")
  end

  test "the same image and manifest, deployed by hand, is the same version" do
    assert version(by_hand("b"), by_hand("b")) == "The same version as staging"
  end

  test "the same image with another manifest is another version" do
    assert version(by_hand("b"), by_hand("c")) ==
             "sha256:aaaaaaaaaaaa Deployed by hand, with no build"
  end
end
