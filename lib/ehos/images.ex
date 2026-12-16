defmodule Ehos.Images do
  @moduledoc """
  Whether an environment runs an image, by the installation's registry prefixes: the same pattern
  the chart writes into the admission policy `ehos-environment-images`, made from the same list
  (D-55, D-237). EHOS refuses an image here that the cluster would refuse later, pod by pod.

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

  defp quoted(prefix),
    do: for(<<c <- prefix>>, into: "", do: if(c in @meta, do: <<?\\, c>>, else: <<c>>))
end
