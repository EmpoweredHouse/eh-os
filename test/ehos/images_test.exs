defmodule Ehos.ImagesTest do
  # D-237: EHOS refuses the images the image policy would, by the same pattern. The pattern below
  # is the one deploy/charts/ehos/tests/operator_admission_test.yaml holds the chart to, for the
  # same prefixes: a change to how either makes it fails one of the two tests.
  use ExUnit.Case, async: true

  alias Ehos.Images

  doctest Ehos.Images

  @moduletag evidence: "D-237"

  @prefixes ["registry.example.com:5000/", "ghcr.io/empoweredhouse/"]
  @chart_pattern ~S"^(registry\.example\.com:5000/|ghcr\.io/empoweredhouse/)[^@]+@sha256:[a-f0-9]{64}$"
  @digest "@sha256:" <> String.duplicate("a", 64)

  # Each image, and whether an environment runs it.
  @images [
    {"ghcr.io/empoweredhouse/ledger" <> @digest, true},
    {"ghcr.io/empoweredhouse/ledger/worker" <> @digest, true},
    {"registry.example.com:5000/team/app" <> @digest, true},
    {"ghcr.io/client-org/demo" <> @digest, false},
    # A prefix ends in a slash: neither a longer name nor the prefix without it.
    {"ghcr.io/empoweredhousex/ledger" <> @digest, false},
    {"ghcr.io/empoweredhouse-x/ledger" <> @digest, false},
    {"ghcr.io/empoweredhouse" <> @digest, false},
    # A repository after the prefix.
    {"ghcr.io/empoweredhouse/" <> @digest, false},
    # A dot is a dot, and the port is part of the prefix.
    {"registryXexample.com:5000/team/app" <> @digest, false},
    {"registry.example.com/team/app" <> @digest, false},
    # At the start only.
    {"evil.example/ghcr.io/empoweredhouse/ledger" <> @digest, false},
    # By digest, never a tag, and the whole image.
    {"ghcr.io/empoweredhouse/ledger:1", false},
    {"ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("A", 64), false},
    {"ghcr.io/empoweredhouse/ledger" <> @digest <> "\n", false}
  ]

  test "makes the pattern the chart writes into the image policy" do
    assert Images.pattern(@prefixes) == @chart_pattern
  end

  test "runs or refuses each image as the chart's pattern does" do
    chart = Regex.compile!(@chart_pattern, [:dollar_endonly])

    for {image, runs?} <- @images do
      assert {image, Images.allowed?(image, @prefixes)} == {image, runs?}
      assert {image, Regex.match?(chart, image)} == {image, runs?}
    end
  end

  # D-237, outcome 3: what a pipeline of `Org/Repo` registers or deploys on ghcr.io is the
  # repository's lowercased path, or under it after a slash; another registry is not narrowed.
  @repository_images [
    {"ghcr.io/org/repo" <> @digest, true},
    {"ghcr.io/org/repo/worker" <> @digest, true},
    {"ghcr.io/org/repo-x" <> @digest, false},
    {"ghcr.io/org/repox" <> @digest, false},
    {"ghcr.io/org/other" <> @digest, false},
    {"ghcr.io/org" <> @digest, false},
    # The registry's name in any case, or with a port, is still ghcr.io.
    {"GHCR.IO/org/other" <> @digest, false},
    {"ghcr.io:443/org/repo" <> @digest, false},
    {"registry.example.com:5000/org/other" <> @digest, true},
    {"evil.example/ghcr.io/org/other" <> @digest, true}
  ]

  test "narrows a pipeline's image on ghcr.io to the path of its repository" do
    assert Images.repository_path("Org/Repo") == "ghcr.io/org/repo"

    for {image, within?} <- @repository_images do
      assert {image, Images.within_repository?(image, "ghcr.io/org/repo")} == {image, within?}
    end
  end

  test "names the path of the pipeline's repository" do
    assert Images.repository_refusal("ghcr.io/org/repo") ==
             "This pipeline can register or deploy only images under ghcr.io/org/repo, the " <>
               "path of the repository it runs in. Push the image under that path, or ask a " <>
               "person who can deploy the application to deploy it."
  end

  test "names the prefixes and the command that adds one" do
    assert Images.refusal(@prefixes) ==
             "This installation runs only images under registry.example.com:5000/, " <>
               "ghcr.io/empoweredhouse/. Push the image under one of them, or ask an operator " <>
               "to add its prefix with `ehosctl upgrade --allowed-image-prefix <prefix>`."
  end
end
