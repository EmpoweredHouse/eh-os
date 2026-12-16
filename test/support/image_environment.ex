defmodule Ehos.ImageEnvironment do
  @moduledoc """
  The environment variables a process of EHOS's image may have (D-242), read from the chart's
  `image-environment.json`: what the image sets, what a pod or a Job of the image may declare, and
  what the release's scripts set. The tests of the image, the chart and the operator hold what
  they read to these lists, so a name nobody added to the file fails them.
  """

  @path "deploy/charts/ehos/image-environment.json"
  @external_resource @path
  @lists @path |> File.read!() |> Jason.decode!()

  @doc "The file the lists are read from, from the repository's root."
  @spec path() :: String.t()
  def path, do: @path

  @doc "The variables the image sets, each with its value, `nil` where any value is allowed."
  @spec image() :: %{String.t() => String.t() | nil}
  def image, do: @lists["image"]

  @doc "The names a pod or a Job of the image may declare, as the file writes them: `EHOS_*` is a prefix."
  @spec pod() :: [String.t()]
  def pod, do: @lists["pod"]

  @doc "The variables the release's scripts set, each with the pattern its value matches."
  @spec release() :: %{String.t() => String.t()}
  def release, do: @lists["release"]

  @doc """
  Whether a pod or a Job of the image may declare `name`.

      iex> Ehos.ImageEnvironment.pod?("EHOS_ROLE")
      true

      iex> Ehos.ImageEnvironment.pod?("LD_PRELOAD")
      false
  """
  @spec pod?(String.t()) :: boolean()
  def pod?(name), do: Enum.any?(pod(), &entry_matches?(&1, name))

  @doc """
  The pattern the chart's tests match a declared name against, as helm-unittest's JSONPath writes
  it: each prefix followed by `.*`, and each name as it is.

      iex> Ehos.ImageEnvironment.pattern() |> String.starts_with?("^(EHOS_.*|BONNY_POD_NAME|")
      true
  """
  @spec pattern() :: String.t()
  def pattern, do: "^(" <> Enum.map_join(pod(), "|", &entry_pattern/1) <> ")$"

  defp entry_pattern(entry) do
    case prefix(entry) do
      nil -> entry
      prefix -> prefix <> ".*"
    end
  end

  defp entry_matches?(entry, name) do
    case prefix(entry) do
      nil -> entry == name
      prefix -> String.starts_with?(name, prefix)
    end
  end

  defp prefix(entry) do
    if String.ends_with?(entry, "*"), do: String.trim_trailing(entry, "*")
  end
end
