defmodule Ehos.Dev.Release do
  @moduledoc """
  Finds an EHOS release as `mix ehos.cluster up --from-release` installs it before the checkout's
  build (D-92): its `release.json` (`docs/releases.md`), read from eh-os's GitHub releases, with
  the image and the chart it names, each by digest.

  eh-os is private, so the release is read with a token that may read its contents: CI's job
  token, as `EHOS_RELEASE_TOKEN`, or a developer's own, from `GITHUB_TOKEN` or `gh auth token`. The
  token goes to GitHub's API alone: the asset is asked of it only at an address under this
  repository's release assets, and the API redirects to where the asset is kept, which Req
  reaches without the token, since it sends credentials on a redirect to the same host only.
  """

  @api "https://api.github.com/repos/EmpoweredHouse/eh-os"
  @image ~r/\Aghcr\.io\/empoweredhouse\/ehos@(sha256:[0-9a-f]{64})\z/
  @chart ~r/\Aoci:\/\/ghcr\.io\/empoweredhouse\/charts\/ehos@sha256:[0-9a-f]{64}\z/
  # A release.json is a few hundred bytes; anything far larger is not one.
  @max_bytes 64 * 1024

  @typedoc "What a release installs: its version, its image and chart by digest, the image's digest."
  @type t :: %{
          version: String.t(),
          image: String.t(),
          chart: String.t(),
          digest: String.t()
        }

  @doc """
  The release `version` names (`"0.6.0"`), or the newest published one for `"newest"`, as it
  installs; `{:error, :not_a_version}` for a `version` that is neither, which the caller names
  its own option in. `opts` may give Req's options, for tests (`:req_options`).
  """
  @spec find(String.t(), String.t(), keyword()) ::
          {:ok, t()} | {:error, :not_a_version | String.t()}
  def find(version, token, opts \\ []) do
    path = if version == "newest", do: "/releases/latest", else: "/releases/tags/v#{version}"

    with :ok <- version_given(version),
         {:ok, release} <- get(@api <> path, token, [], opts),
         {:ok, url} <- release_json_url(release),
         :ok <- api_asset(url),
         {:ok, bytes} <-
           get(
             url,
             token,
             [headers: [{"accept", "application/octet-stream"}], decode_body: false],
             opts
           ) do
      described(bytes, release["tag_name"])
    end
  end

  defp version_given(version) do
    if version == "newest" or match?({:ok, _}, Version.parse(version)),
      do: :ok,
      else: {:error, :not_a_version}
  end

  # The token goes to the API's own address for an asset, nowhere else.
  defp api_asset(url) do
    if String.starts_with?(url, @api <> "/releases/assets/"),
      do: :ok,
      else: {:error, "EHOS's release names its release.json at an unexpected address"}
  end

  defp release_json_url(%{"assets" => assets, "tag_name" => tag}) when is_list(assets) do
    case Enum.find(assets, &(is_map(&1) and &1["name"] == "release.json")) do
      # Its size is said before it is asked for: one far larger is not a release.json.
      %{"size" => size} when is_integer(size) and size > @max_bytes ->
        {:error, "The release.json of EHOS's release #{tag} is not one: #{size} bytes"}

      %{"url" => url} when is_binary(url) ->
        {:ok, url}

      _none ->
        {:error, "EHOS's release #{tag} has no release.json"}
    end
  end

  defp release_json_url(_other), do: {:error, "GitHub's answer for EHOS's release is not one"}

  defp described(bytes, tag) when is_binary(bytes) and byte_size(bytes) <= @max_bytes do
    with {:ok,
          %{
            "schema" => "ehos.release/v1",
            "component" => "ehos",
            "version" => version,
            "image" => image,
            "chart" => chart
          }}
         when is_binary(version) and is_binary(image) and is_binary(chart) <-
           Jason.decode(bytes),
         true <- "v" <> version == tag,
         [_image, digest] <- Regex.run(@image, image),
         true <- chart =~ @chart do
      {:ok, %{version: version, image: image, chart: chart, digest: digest}}
    else
      _other ->
        {:error,
         "The release.json of EHOS's release #{tag} names no version, image and chart of " <>
           "EmpoweredHouse's by digest"}
    end
  end

  defp described(_bytes, tag),
    do: {:error, "The release.json of EHOS's release #{tag} is not one"}

  defp get(url, token, extra, opts) do
    {:ok, _apps} = Application.ensure_all_started(:req)
    headers = [{"x-github-api-version", "2022-11-28"} | Keyword.get(extra, :headers, [])]

    request =
      [
        url: url,
        auth: {:bearer, token},
        headers: headers,
        retry: :transient,
        receive_timeout: 60_000,
        # The redirect's address is a signed link to a private asset: not for the log.
        redirect_log_level: false
      ] ++ Keyword.drop(extra, [:headers]) ++ Keyword.get(opts, :req_options, [])

    case Req.get(request) do
      {:ok, %Req.Response{status: 200, body: body}} ->
        {:ok, body}

      {:ok, %Req.Response{status: status}} ->
        {:error,
         "GitHub answered #{status} for #{url}: the token must read EmpoweredHouse/eh-os, and " <>
           "the release must exist"}

      {:error, exception} ->
        {:error, "GitHub could not be reached for #{url}: #{Exception.message(exception)}"}
    end
  end
end
