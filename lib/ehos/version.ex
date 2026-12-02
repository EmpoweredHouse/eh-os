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
    deps: [Ehos.Applications],
    exports: [History]

  alias Ehos.Applications.EhosYaml
  alias Ehos.Applications.Manifest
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
  The configuration `config/runtime.exs` gives this module from the environment `env`
  (`System.get_env/0`'s map): `commit:` from `EHOS_COMMIT`, `nil` when it is unset or empty.

      iex> Ehos.Version.from_env!(%{"EHOS_COMMIT" => "3f9c2a1"})
      [commit: "3f9c2a1"]
      iex> Ehos.Version.from_env!(%{"EHOS_COMMIT" => ""})
      [commit: nil]
      iex> Ehos.Version.from_env!(%{})
      [commit: nil]
  """
  @spec from_env!(%{optional(String.t()) => String.t()}) :: [commit: String.t() | nil]
  def from_env!(env), do: [commit: built_from(env["EHOS_COMMIT"])]

  defp built_from(commit) when commit in [nil, ""], do: nil
  defp built_from(commit), do: commit

  @doc "The interfaces EHOS produces, each as `<name>/v<N>`."
  @spec produces() :: [String.t()]
  def produces, do: @produces

  @doc "The interfaces EHOS accepts: every `ehos.yaml` and manifest version its checks take."
  @spec accepts() :: [String.t()]
  def accepts, do: EhosYaml.versions() ++ Manifest.versions()

  @doc "The versions of other components EHOS requires, as Elixir version requirements."
  @spec requires() :: %{optional(String.t()) => String.t()}
  def requires, do: @requires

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
  A release's `release.json` (`ehos.release/v1`, `docs/releases.md`): `describe/1`, and what the
  release installs, each field only when given (D-92):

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
    |> Map.merge(installs)
  end
end
