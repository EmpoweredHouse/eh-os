defmodule EhosWeb.Docs do
  @moduledoc """
  Links the console to EHOS's documentation: the repository's `docs/`, on GitHub, as it is at the
  commit that runs. The version does not say which commit that is, since `main` keeps the last
  release's version until the next one (D-205), so a build links to the commit it was built from,
  or to `main` when it does not know it, as a build from a working tree does not. A commit built
  locally and never pushed is not on GitHub, so such a build's links are not found there; CI's
  builds name commits it has.
  """

  @repository "https://github.com/EmpoweredHouse/eh-os"

  @doc """
  The address of `path`, under `docs/`, at the commit that runs.

      iex> EhosWeb.Docs.url("architecture/operation/promotion.md", "3f9c2a1")
      "https://github.com/EmpoweredHouse/eh-os/blob/3f9c2a1/docs/architecture/operation/promotion.md"

      iex> EhosWeb.Docs.url("manifest.md", nil)
      "https://github.com/EmpoweredHouse/eh-os/blob/main/docs/manifest.md"
  """
  @spec url(String.t(), String.t() | nil) :: String.t()
  def url(path, commit \\ Ehos.Version.commit()) when is_binary(path),
    do: "#{@repository}/blob/#{ref(commit)}/docs/#{path}"

  @doc """
  The address of `commit` on GitHub, or `nil` when it names no commit there.

      iex> EhosWeb.Docs.commit_url("3f9c2a1")
      "https://github.com/EmpoweredHouse/eh-os/commit/3f9c2a1"

      iex> EhosWeb.Docs.commit_url(nil)
      nil
  """
  @spec commit_url(String.t() | nil) :: String.t() | nil
  def commit_url(commit), do: if(sha?(commit), do: "#{@repository}/commit/#{commit}")

  @doc """
  The address of the list of EHOS's releases on GitHub.

      iex> EhosWeb.Docs.releases_url()
      "https://github.com/EmpoweredHouse/eh-os/releases"
  """
  @spec releases_url() :: String.t()
  def releases_url, do: "#{@repository}/releases"

  defp ref(commit), do: if(sha?(commit), do: commit, else: "main")

  # A commit as the builds give it, a SHA; anything else names no commit GitHub has.
  defp sha?(commit), do: is_binary(commit) and commit =~ ~r/\A[0-9a-f]{7,40}\z/
end
