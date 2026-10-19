defmodule EhosWeb.Docs do
  @moduledoc """
  Where the console links to EHOS's documentation: the repository's `docs/`, on GitHub, as it is
  at the version that runs. A release links to its tag, so the page describes what runs; a build
  between releases (`-dev`) links to `main`, which has no tag yet.
  """

  @repository "https://github.com/EmpoweredHouse/eh-os"

  @doc """
  The address of `path`, under `docs/`, at the version that runs.

      iex> EhosWeb.Docs.url("architecture/operation/promotion.md", "0.11.0")
      "https://github.com/EmpoweredHouse/eh-os/blob/v0.11.0/docs/architecture/operation/promotion.md"

      iex> EhosWeb.Docs.url("manifest.md", "0.12.0-dev")
      "https://github.com/EmpoweredHouse/eh-os/blob/main/docs/manifest.md"
  """
  @spec url(String.t(), String.t()) :: String.t()
  def url(path, version \\ Ehos.Version.version()) when is_binary(path),
    do: "#{@repository}/blob/#{ref(version)}/docs/#{path}"

  defp ref(version) do
    case Version.parse(version) do
      {:ok, %Version{pre: []}} -> "v" <> version
      _pre_release_or_not_a_version -> "main"
    end
  end
end
