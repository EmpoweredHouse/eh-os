defmodule Ehos.Images do
  @moduledoc """
  Whether an environment runs an image, by the installation's registry prefixes: the same pattern
  the chart writes into the admission policy `ehos-environment-images`, made from the same list
  (D-55, D-237). EHOS refuses an image here that the cluster would refuse later, pod by pod.

  Within those prefixes, a pipeline's image on `ghcr.io` is narrowed to the path of the repository
  it runs in (`within_repository?/2`), where the template publishes it (D-237).

  `test/ehos/images_test.exs` holds this module to the pattern the chart renders.
  """

  use Boundary

  # Go's regexp.QuoteMeta, which the chart's regexQuoteMeta is: the characters it escapes.
  @meta ~c"\\.+*?()|[]{}^$"

  @doc """
  The RE2 pattern the chart's `ehos.allowedImagesPattern` makes of `prefixes`: one of them, then a
  repository, then a digest, never a tag.

      iex> Ehos.Images.pattern(["ghcr.io/empoweredhouse/"])
      "^(ghcr\\\\.io/empoweredhouse/)[^@]+@sha256:[a-f0-9]{64}$"
  """
  @spec pattern([String.t(), ...]) :: String.t()
  def pattern([_ | _] = prefixes),
    do: "^(#{Enum.map_join(prefixes, "|", &quoted/1)})[^@]+@sha256:[a-f0-9]{64}$"

  @doc """
  Whether an environment runs `image` when the installation allows `prefixes`: whether it matches
  `pattern/1`, as the admission policy matches a pod's image.

      iex> Ehos.Images.allowed?("ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64), ["ghcr.io/empoweredhouse/"])
      true
      iex> Ehos.Images.allowed?("ghcr.io/client-org/ledger@sha256:" <> String.duplicate("a", 64), ["ghcr.io/empoweredhouse/"])
      false
  """
  @spec allowed?(String.t(), [String.t(), ...]) :: boolean()
  def allowed?(image, prefixes) when is_binary(image),
    # `$` ends the image, as RE2's does, never before a newline that ends it.
    do: prefixes |> pattern() |> Regex.compile!([:dollar_endonly]) |> Regex.match?(image)

  @doc """
  What a refusal of an image outside `prefixes` says: which prefixes the installation runs images
  from, and who adds one.
  """
  @spec refusal([String.t(), ...]) :: String.t()
  def refusal([_ | _] = prefixes) do
    "This installation runs only images under #{Enum.join(prefixes, ", ")}. Push the image " <>
      "under one of them, or ask an operator to add its prefix with " <>
      "`ehosctl upgrade --allowed-image-prefix <prefix>`."
  end

  @doc """
  The path on `ghcr.io` of the GitHub repository `repository`, `owner/name` as GitHub's token names
  it: lowercased, as the template publishes to `ghcr.io/${GITHUB_REPOSITORY,,}`.

      iex> Ehos.Images.repository_path("EmpoweredHouse/Ledger")
      "ghcr.io/empoweredhouse/ledger"
  """
  @spec repository_path(String.t()) :: String.t()
  def repository_path(repository) when is_binary(repository),
    do: "ghcr.io/" <> String.downcase(repository)

  @doc """
  Whether `image`, pinned by digest, is within `path`, a repository's on `ghcr.io`
  (`repository_path/1`): an image on `ghcr.io` is `path` or under it after a slash; an image on
  another registry is not narrowed, since no other registry's names follow GitHub's.

      iex> Ehos.Images.within_repository?("ghcr.io/o/r/worker@sha256:" <> String.duplicate("a", 64), "ghcr.io/o/r")
      true
      iex> Ehos.Images.within_repository?("ghcr.io/o/r-x@sha256:" <> String.duplicate("a", 64), "ghcr.io/o/r")
      false
  """
  @spec within_repository?(String.t(), String.t()) :: boolean()
  def within_repository?(image, path) when is_binary(image) and is_binary(path) do
    [name | _digest] = String.split(image, "@", parts: 2)

    not ghcr?(name) or name == path or String.starts_with?(name, path <> "/")
  end

  # The registry is the name's first part; ghcr.io in any case or with a port is ghcr.io still,
  # and such a name is then outside every path repository_path/1 makes.
  defp ghcr?(name) do
    [registry | _rest] = String.split(name, "/", parts: 2)
    [host | _port] = String.split(registry, ":", parts: 2)
    String.downcase(host) == "ghcr.io"
  end

  @doc """
  What a refusal of a pipeline's image outside `path`, its repository's on `ghcr.io`, says.
  """
  @spec repository_refusal(String.t()) :: String.t()
  def repository_refusal(path) when is_binary(path) do
    "This pipeline can register or deploy only images under #{path}, the path of the " <>
      "repository it runs in. Push the image under that path, or ask a person who can deploy " <>
      "the application to deploy it."
  end

  defp quoted(prefix),
    do: for(<<c <- prefix>>, into: "", do: if(c in @meta, do: <<?\\, c>>, else: <<c>>))
end
