defmodule Ehos.Dev.Ehosctl do
  @moduledoc """
  Fetches the `ehosctl` release eh-os's tooling runs, pinned: the server check drives it as an
  installation administrator does (D-85, D-109), and the tests of `ehosctl` as a developer does
  (`Ehos.Ehosctl`).

  `binary/2` is the release's binary for this machine, `ehosctl_<os>_<arch>` of the ehos-tools
  release `version/0` names, downloaded through GitHub's API, and checked against the release's
  `SHA256SUMS` and against the SHA-256 pinned here for it.
  """

  # The release eh-os's tooling runs, in one place. Moving it to one that pins other versions of
  # OpenTofu, Helm or kubectl moves .tool-versions and the ehos_platform pin with it
  # (tools/ehos_dev/test/ehos/dev/pins_test.exs).
  @version "0.46.0"

  # The SHA-256 of each binary of that release, as the release's SHA256SUMS lists them
  # (`<sha256>  <asset>`, a line each), copied from it once it is tagged. SHA256SUMS comes from the
  # same release as the binary, so it says the download is whole, not that it is the build pinned
  # here: a release replaced since is refused. A download is refused while its asset has no line
  # here. Copied from v0.46.0 on 22 November 2026: from 0.45.0 on, `ehosctl env template
  # service-entry` manages a template's service entries (EmpoweredHouse/ehos-tools#1008), which the
  # cluster test of D-188 runs (#1789). It runs the OpenTofu, Helm and kubectl that .tool-versions
  # names, as v0.37.0 did.
  @pinned_sha256sums """
  20852708c169d1e61583482ae0ae2d5e57c719f6db61c50085352c827a8c5c7f  ehosctl_linux_arm64
  34b55ffff2ac547a1824743730348cfd5a360f9a755309892a77542b8a28c590  ehosctl_linux_x64
  27959faf24d404856057266902c2b0147d792f0dbe49903103a70314bf15e4c9  ehosctl_macos_arm64
  ffdd8b038feaa375d6df382695a7c5e9dd6fd6dea750a821b1f9beb8dc7f5635  ehosctl_macos_x64
  """
  @repository "EmpoweredHouse/ehos-tools"
  @api "https://api.github.com/repos/#{@repository}"
  # A binary is about ten megabytes; one far larger is not one.
  @max_bytes 100 * 1024 * 1024

  @doc "The version of `ehosctl` eh-os's tooling runs."
  @spec version() :: String.t()
  def version, do: @version

  @doc """
  Where this checkout keeps the pinned release's binary, `_build/ehosctl/<version>`: the server
  check, the cluster tests and `mix ehos.ehosctl.fetch` share it, so a binary downloaded once is
  run again, checked by its SHA-256, with nothing asked of GitHub (#867).
  """
  @spec dir() :: Path.t()
  def dir, do: Path.join(Ehos.Dev.root(), "_build/ehosctl/#{@version}")

  @doc """
  Downloads the pinned release's binary for this machine into `dir` as `ehosctl`, executable by
  this user alone, once it matches the release's `SHA256SUMS` and the SHA-256 pinned here; one
  already there whose SHA-256 is the pinned one is kept, with nothing asked of GitHub.

  ehos-tools is public: `token`, a GitHub token or `nil`, only lifts GitHub's limit on requests
  without one, which a machine behind a shared address can reach. A token of spaces alone counts
  as none, and one with a character a GitHub token does not have is refused before any request.
  `opts` may give Req's options, for tests (`:req_options`), `:asset`, the binary's name, for
  another machine than this one, and `:pinned`, other lines than those pinned here, for tests.
  """
  @spec binary(Path.t(), String.t() | nil, keyword()) ::
          {:ok, Path.t()} | {:error, String.t()}
  def binary(dir, token, opts \\ []) do
    path = Path.join(dir, "ehosctl")
    # A value from a file of variables may end with a newline; one of spaces alone is none.
    token = if is_binary(token), do: String.trim(token), else: ""

    with {:ok, asset} <- Keyword.get_lazy(opts, :asset, &asset/0) |> asset_name(),
         {:ok, pinned} <- pinned(Keyword.get(opts, :pinned, @pinned_sha256sums), asset) do
      if kept?(path, pinned),
        do: {:ok, path},
        else: fetch(path, token, asset, pinned, opts)
    end
  end

  # One downloaded before whose SHA-256 is still the pinned one is run again, with no request:
  # `down` after a check, on the same machine, makes none. The path is in the caller's directory,
  # `_build/ehosctl/<version>` or a test's own; never a request's. CI restores that directory from
  # a cache (#867), so only a file of a binary's size is read: the binary's own path is never a
  # link, whose target could change after the check, nor a device or a pipe.
  # sobelow_skip ["Traversal.FileModule"]
  defp kept?(path, pinned) do
    with {:ok, %File.Stat{type: :regular, size: size}} when size <= @max_bytes <- File.lstat(path),
         {:ok, bytes} <- File.read(path) do
      sha256(bytes) == pinned
    else
      _other -> false
    end
  end

  # sobelow_skip ["Traversal.FileModule"]
  defp fetch(path, token, asset, pinned, opts) do
    with :ok <- well_formed(token),
         {:ok, assets} <- release(token, opts),
         {:ok, sums} <- download(token, assets, "SHA256SUMS", opts),
         {:ok, binary} <- download(token, assets, asset, opts),
         {:ok, expected} <- listed(sums, asset),
         :ok <- matches(binary, expected, pinned, asset) do
      # Written beside it and renamed over it, so a link at the path is replaced, not followed,
      # and nothing runs a binary half written.
      File.mkdir_p!(Path.dirname(path))
      partial = path <> ".#{System.unique_integer([:positive])}"
      File.write!(partial, binary, [:exclusive])
      File.chmod!(partial, 0o700)
      File.rename!(partial, path)
      {:ok, path}
    end
  end

  defp sha256(bytes), do: :sha256 |> :crypto.hash(bytes) |> Base.encode16(case: :lower)

  defp asset_name({:error, _} = error), do: error
  defp asset_name(asset), do: {:ok, asset}

  defp pinned(sums, asset) do
    case sum(sums, asset) do
      nil ->
        {:error,
         "Ehos.Dev.Ehosctl pins no SHA-256 for #{asset} of v#{@version}: copy its line from the " <>
           "release's SHA256SUMS"}

      sum ->
        {:ok, sum}
    end
  end

  defp release(token, opts) do
    case github(token, "#{@api}/releases/tags/v#{@version}", [], opts) do
      {:ok, %Req.Response{status: 200, body: %{"assets" => assets}}} when is_list(assets) ->
        {:ok, assets}

      {:ok, %Req.Response{status: status}} when status in [401, 403, 429] ->
        {:error, refused(status, token, "#{@repository}'s release v#{@version}")}

      {:ok, %Req.Response{status: status}} ->
        {:error, "#{@repository}'s release v#{@version} was not found: GitHub answered #{status}"}

      {:error, exception} ->
        {:error, "GitHub could not be reached: #{Exception.message(exception)}"}
    end
  end

  defp listed(sums, asset) do
    case sum(sums, asset) do
      nil -> {:error, "SHA256SUMS of v#{@version} names no #{asset}"}
      sum -> {:ok, sum}
    end
  end

  defp matches(binary, expected, pinned, asset) do
    actual = sha256(binary)

    cond do
      actual != expected ->
        {:error, "#{asset} of v#{@version} is not the one SHA256SUMS names: #{actual}"}

      actual != pinned ->
        {:error, "#{asset} of v#{@version} is not the build Ehos.Dev.Ehosctl pins: #{actual}"}

      true ->
        :ok
    end
  end

  # The SHA-256 a SHA256SUMS text gives `asset`, or nil.
  defp sum(sha256sums, asset) do
    Enum.find_value(String.split(sha256sums, "\n", trim: true), fn line ->
      case String.split(line) do
        [sum, ^asset] -> String.downcase(sum)
        _other -> nil
      end
    end)
  end

  # The API answers with a redirect to the file's storage, which Req follows without the token:
  # it sends credentials on a redirect to the same host only.
  defp download(token, assets, name, opts) do
    url =
      Enum.find_value(assets, fn asset ->
        is_map(asset) and asset["name"] == name and is_integer(asset["size"]) and
          asset["size"] <= @max_bytes and asset["url"]
      end)

    with true <-
           (is_binary(url) and String.starts_with?(url, @api <> "/releases/assets/")) ||
             {:error, "#{@repository}'s release v#{@version} has no #{name} to download"},
         {:ok, %Req.Response{status: 200, body: body}} when is_binary(body) <-
           github(
             token,
             url,
             [headers: [{"accept", "application/octet-stream"}], decode_body: false],
             opts
           ) do
      {:ok, body}
    else
      {:ok, %Req.Response{status: status}} ->
        {:error, not_downloaded(status, token, "#{name} of v#{@version}")}

      {:error, %{__exception__: true} = exception} ->
        {:error, "#{name} of v#{@version}: #{Exception.message(exception)}"}

      {:error, message} ->
        {:error, message}
    end
  end

  defp github(token, url, extra, opts) do
    {:ok, _apps} = Application.ensure_all_started(:req)
    headers = [{"x-github-api-version", "2022-11-28"} | Keyword.get(extra, :headers, [])]

    Req.get(
      [
        url: url,
        headers: headers,
        retry: :transient,
        receive_timeout: 60_000,
        # A redirect's address is a signed link to an asset: not for the log.
        redirect_log_level: false
      ] ++
        auth(token) ++ Keyword.drop(extra, [:headers]) ++ Keyword.get(opts, :req_options, [])
    )
  end

  # Mint refuses a header value with a control character or one outside ASCII, and its error
  # prints the value: such a token is refused here, without it, before any request.
  defp well_formed(token) do
    if token =~ ~r/\A[\x21-\x7e]*\z/,
      do: :ok,
      else:
        {:error,
         "EHOSCTL_RELEASE_TOKEN holds a character a GitHub token does not have. Set it again, " <>
           "or unset it: ehos-tools is public"}
  end

  # The API redirects a download to the storage that keeps the file, which Req reaches without
  # the token, so the status may be that storage's rather than GitHub's verdict on the token.
  defp not_downloaded(status, "", what) when status in [403, 429] do
    "#{what}: GitHub, or the storage it sends the file from, answered #{status}. Without a " <>
      "token, GitHub's limit on requests may be reached: set EHOSCTL_RELEASE_TOKEN to a GitHub " <>
      "token, such as `gh auth token` prints, and run it again"
  end

  defp not_downloaded(status, _token, what),
    do: "#{what}: GitHub, or the storage it sends the file from, answered #{status}"

  defp auth(""), do: []
  defp auth(token), do: [auth: {:bearer, token}]

  # What to say when GitHub refuses a request: ehos-tools is public, so a token only lifts the
  # limit on requests, and a token GitHub refuses is worse than none.
  defp refused(401, "", what), do: "GitHub answered 401 for #{what}"

  defp refused(401, _token, what) do
    "GitHub refused EHOSCTL_RELEASE_TOKEN for #{what} (401). ehos-tools is public: unset " <>
      "EHOSCTL_RELEASE_TOKEN, or set it to a GitHub token that is still valid, and run it again"
  end

  defp refused(status, "", what) do
    "GitHub answered #{status} for #{what}: its limit on requests may be reached. Set " <>
      "EHOSCTL_RELEASE_TOKEN to a GitHub token, such as `gh auth token` prints, and run it again"
  end

  defp refused(status, _token, what) do
    "GitHub answered #{status} for #{what} with EHOSCTL_RELEASE_TOKEN: its limit on requests " <>
      "may be reached, or the token may not be allowed. Wait, or set EHOSCTL_RELEASE_TOKEN to " <>
      "another token, and run it again"
  end

  # The release's name for this machine's binary.
  defp asset do
    case :os.type() do
      {:unix, :darwin} -> "ehosctl_macos_" <> arch()
      {:unix, :linux} -> "ehosctl_linux_" <> arch()
      other -> {:error, "ehosctl is released for macOS and Linux, not #{inspect(other)}"}
    end
  end

  defp arch do
    architecture = :erlang.system_info(:system_architecture) |> to_string()
    if String.starts_with?(architecture, ["aarch64", "arm64"]), do: "arm64", else: "x64"
  end
end
