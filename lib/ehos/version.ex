defmodule Ehos.Version do
  @moduledoc """
  What this EHOS is and what it works with (D-91): its version, the commit it was built from, the
  interfaces it produces and accepts, and the versions of other components it requires.

  An interface is named and versioned as the documents are, `<name>/v<N>`. What EHOS accepts is
  read from the checks that accept it, never written beside them, so a schema a check starts to
  take is listed without anyone remembering to. A release's `release.json` is written from
  `release/1` (`mix ehos.release.file`), and `GET /api/v1` answers with `describe/1`, so the two
  cannot disagree.
  """

  use Boundary,
    deps: [Ehos.Applications, Ehos.Assistants, Ehos.Bundle, Ehos.EiExport, Ehos.Landscape],
    exports: [History]

  alias Ehos.Applications.EhosYaml
  alias Ehos.Applications.Manifest
  alias Ehos.Assistants.Document, as: AssistantDocument
  alias Ehos.Bundle
  alias Ehos.EiExport.Document, as: ExportDocument
  alias Ehos.Landscape.Document, as: GraphDocument
  alias Ehos.Version.Settings

  @version Mix.Project.config()[:version]

  # D-91: `ehos.api/v1` is EHOS's API, at /api/v1. `ehos.credential/v1` is the credential of D-33,
  # which ehos_contract_auth verifies; its version is carried by releases only, never on the wire,
  # and is raised with a change that an older verifier would read wrongly. `ehos.bus/v1` is what
  # the bus proxy role serves an application's bus adapter (D-210), at /v1.
  @produces ["ehos.api/v1", "ehos.bus/v1", "ehos.credential/v1"]

  # D-91: the oldest `ehosctl` this EHOS serves in full, raised by hand in the pull request that
  # changes or removes a route it uses, beside that change's **Breaking:** changelog fragment. It
  # names a released version (D-205).
  @requires %{"ehosctl" => ">= 0.3.0"}

  # D-268: the oldest Kubernetes a local cluster may run for this release, `major.minor`. 1.37 for
  # the fault D-148 found on 1.36. The release workflow proves it: its `OLDEST_K3S` is a k3s of this
  # Kubernetes (test/release_workflow_test.exs), and the release stops if release.json names
  # another.
  @oldest_kubernetes "1.37"

  @doc """
  EHOS's version, from `mix.exs`: the last release's `X.Y.Z`, which `main` keeps until the next
  release (D-205). `commit/0` tells one build from another.
  """
  @spec version() :: String.t()
  def version, do: @version

  @doc """
  The commit this build was made from, as its image's `EHOS_COMMIT` says: CI's builds, and
  `mix ehos.cluster deploy`'s from a checkout without changes. `nil` when it was not given.
  """
  @spec commit() :: String.t() | nil
  def commit, do: Settings.current().commit()

  @doc """
  The digest of the image the governance plane runs, as the chart's `EHOS_IMAGE_DIGEST` says (D-249):
  `sha256:` and 64 lowercase hex digits. `nil` in a process other than the governance plane's,
  such as the operator, or in one started without the chart.
  """
  @spec image_digest() :: String.t() | nil
  def image_digest, do: Settings.current().image_digest()

  @doc """
  The configuration `config/runtime.exs` gives this module from the environment `env`
  (`System.get_env/0`'s map): `commit:` from `EHOS_COMMIT` and `image_digest:` from
  `EHOS_IMAGE_DIGEST` (D-249), each `nil` when it is unset or empty. It raises on a digest that is
  not `sha256:` and 64 lowercase hex digits, so no process starts with one.

      iex> Ehos.Version.from_env!(%{"EHOS_COMMIT" => "3f9c2a1"})
      [commit: "3f9c2a1", image_digest: nil]
      iex> Ehos.Version.from_env!(%{"EHOS_COMMIT" => "", "EHOS_IMAGE_DIGEST" => ""})
      [commit: nil, image_digest: nil]
      iex> Ehos.Version.from_env!(%{})
      [commit: nil, image_digest: nil]

  A digest, and two values that are not one:

      iex> digest = "sha256:" <> String.duplicate("a1", 32)
      iex> Ehos.Version.from_env!(%{"EHOS_IMAGE_DIGEST" => digest})[:image_digest] == digest
      true

      iex> Ehos.Version.from_env!(%{"EHOS_IMAGE_DIGEST" => "sha256:" <> String.duplicate("A1", 32)})
      ** (ArgumentError) EHOS_IMAGE_DIGEST: not sha256: and 64 lowercase hex digits

      iex> Ehos.Version.from_env!(%{"EHOS_IMAGE_DIGEST" => "ghcr.io/empoweredhouse/ehos@sha256:" <> String.duplicate("a1", 32)})
      ** (ArgumentError) EHOS_IMAGE_DIGEST: not sha256: and 64 lowercase hex digits
  """
  @spec from_env!(%{optional(String.t()) => String.t()}) :: [
          commit: String.t() | nil,
          image_digest: String.t() | nil
        ]
  def from_env!(env) do
    [
      commit: built_from(env["EHOS_COMMIT"]),
      image_digest: image_digest!(env["EHOS_IMAGE_DIGEST"])
    ]
  end

  defp built_from(commit) when commit in [nil, ""], do: nil
  defp built_from(commit), do: commit

  defp image_digest!(digest) when digest in [nil, ""], do: nil

  defp image_digest!(digest) do
    if digest =~ ~r/\Asha256:[0-9a-f]{64}\z/,
      do: digest,
      else: raise(ArgumentError, "EHOS_IMAGE_DIGEST: not sha256: and 64 lowercase hex digits")
  end

  @doc "The interfaces EHOS produces, each as `<name>/v<N>`."
  @spec produces() :: [String.t()]
  def produces, do: @produces

  @doc """
  The interfaces EHOS accepts, each read from the module that reads it: every `ehos.yaml` and
  manifest version its checks take, every version of a build's index, `bundle.json` (D-146), and
  the versions of the three documents an application may send with a deployment, its graph
  documents (D-123), its assistant document (D-214) and its export document (D-EI); a build
  carries the first two. A graph document is optional to a deployment: one of another version is
  skipped, and the deployment kept.
  """
  @spec accepts() :: [String.t()]
  def accepts,
    do:
      EhosYaml.versions() ++
        Manifest.versions() ++
        Bundle.versions() ++
        GraphDocument.versions() ++ AssistantDocument.versions() ++ ExportDocument.versions()

  @doc "The versions of other components EHOS requires, as Elixir version requirements."
  @spec requires() :: %{optional(String.t()) => String.t()}
  def requires, do: @requires

  @doc """
  The oldest Kubernetes, `major.minor`, that a local cluster may run for this release (D-268).
  `ehosctl local`, not released yet, is to refuse to upgrade an older cluster, since k3d cannot
  move it to another k3s.
  """
  @spec oldest_kubernetes() :: String.t()
  def oldest_kubernetes, do: @oldest_kubernetes

  @doc """
  This EHOS, as the fields every component's description shares (D-91). `:commit` replaces the
  build's own, for a release written from a checkout.
  """
  @spec describe(keyword()) :: map()
  def describe(opts \\ []) do
    %{
      "component" => "ehos",
      "version" => version(),
      "commit" => Keyword.get_lazy(opts, :commit, &commit/0),
      "produces" => produces(),
      "accepts" => accepts(),
      "requires" => requires()
    }
  end

  @doc """
  A release's `release.json` (`ehos.release/v1`, `docs/releases.md`): `describe/1`, the oldest
  Kubernetes a local cluster may run for it (D-268), and what the release installs, each field
  only when given (D-92):

    * `:image` — the image index, by digest;
    * `:chart` — the chart, `oci://…@sha256:…`;
    * `:modules` — the OpenTofu modules' asset, `%{"asset" => name, "sha256" => hex}`;
    * `:migrates` — whether the release changes the governance database since the previous one.
  """
  @spec release(keyword()) :: map()
  def release(opts) do
    installs =
      for key <- [:image, :chart, :modules, :migrates],
          Keyword.has_key?(opts, key),
          into: %{},
          do: {Atom.to_string(key), opts[key]}

    opts
    |> describe()
    |> Map.put("schema", "ehos.release/v1")
    |> Map.put("oldest_kubernetes", @oldest_kubernetes)
    |> Map.merge(installs)
  end
end
