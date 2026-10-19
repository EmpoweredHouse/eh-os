defmodule EhosWeb.Docs do
  @moduledoc """
  Where the console links to EHOS's documentation: the repository's `docs/`, on GitHub, as it is
  at the version that runs. A release links to its tag, so the page describes what runs; a build
  between releases (`-dev`) links to the commit it was built from, or to `main` when it does not
  know it, as a build from a working tree does not. A commit built locally and never pushed is not
  on GitHub, so such a build's links are not found there; CI's builds name commits it has.
  """

  @repository "https://github.com/EmpoweredHouse/eh-os"

  @doc """
  The address of `path`, under `docs/`, at the version that runs.

      iex> EhosWeb.Docs.url("architecture/operation/promotion.md", "0.11.0", nil)
      "https://github.com/EmpoweredHouse/eh-os/blob/v0.11.0/docs/architecture/operation/promotion.md"

      iex> EhosWeb.Docs.url("manifest.md", "0.12.0-dev", "3f9c2a1")
      "https://github.com/EmpoweredHouse/eh-os/blob/3f9c2a1/docs/manifest.md"

      iex> EhosWeb.Docs.url("manifest.md", "0.12.0-dev", nil)
      "https://github.com/EmpoweredHouse/eh-os/blob/main/docs/manifest.md"
  """
  @spec url(String.t(), String.t(), String.t() | nil) :: String.t()
  def url(path, version \\ Ehos.Version.version(), commit \\ Ehos.Version.commit())
      when is_binary(path),
      do: "#{@repository}/blob/#{ref(version, commit)}/docs/#{path}"

  defp ref(version, commit) do
    case Version.parse(version) do
      {:ok, %Version{pre: [], build: nil}} -> "v" <> version
      _between_releases -> if(sha?(commit), do: commit, else: "main")
    end
  end

  # A commit as the builds give it, a SHA; anything else names no commit GitHub has.
  defp sha?(commit), do: is_binary(commit) and commit =~ ~r/\A[0-9a-f]{7,40}\z/
end
