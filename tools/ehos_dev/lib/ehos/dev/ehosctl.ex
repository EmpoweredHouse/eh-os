defmodule Ehos.Dev.Ehosctl do
  @moduledoc """
  Fetches the `ehosctl` release eh-os's tooling runs, pinned: the server check drives it as an
  installation administrator does (D-85, D-109), and the tests of `ehosctl` as a developer does
  (`Ehos.Ehosctl`).

  `binary/2` is the release's binary for this machine, `ehosctl_<os>_<arch>` of the ehos-tools
  release `version/0` names, downloaded from the release's page on GitHub, and checked against the
  release's `SHA256SUMS` and against the SHA-256 pinned here for it.
  """

  # The release eh-os's tooling runs, in one place. Moving it to one that pins other versions of
  # OpenTofu, Helm or kubectl moves .tool-versions and the ehos_platform pin with it
  # (tools/ehos_dev/test/ehos/dev/pins_test.exs).
  # Its template's Erlang and Elixir (`Ehosctl.Template` in ehos-tools) are TEMPLATE_ERLANG and
  # TEMPLATE_ELIXIR in tools/ehos_dev/priv/events/init.Dockerfile, which no test compares.
  @version "0.79.0"

  # The SHA-256 of each binary of that release, as the release's SHA256SUMS lists them
  # (`<sha256>  <asset>`, a line each), copied from it once it is tagged. SHA256SUMS comes from the
  # same release as the binary, so it says the download is whole, not that it is the build pinned
  # here: a release replaced since is refused. A download is refused while its asset has no line
  # here. Copied from v0.79.0 on 31 December 2026: its ehos_platform pins the same OpenTofu, Helm and
  # kubectl as the one pinned in tools/ehos_dev/mix.exs, so the pin there stays. From 0.79.0 on,
  # `server recovery-kit` writes the kit in `~/.ehos/<installation>/recovery-kits/` and no longer in
  # the current directory (EmpoweredHouse/ehos-tools#1969), the installation `local` is never the
  # current one, and `server status` shows the nodes as a short table; the server check reads only
  # its first line. From 0.78.0 on, `ehosctl init` makes an application from ehos_app 0.52.0, on
  # ehos_contract 0.23.0, whose production session cookie starts with `__Host-`. From 0.76.0 on,
  # `install` and `upgrade` need `GHCR_TOKEN` only for a private package, and the programs ehosctl
  # starts no longer get it, and the texts of its commands say "current"
  # for "in force", whose JSON does not change. From 0.75.0 on, the text of every command
  # follows one set of shapes, and `db tunnel` prints each value of the connection with its label at
  # the line's start, which the Stage 14 closing test reads (EmpoweredHouse/ehos-tools#1754). Its
  # records and lists kept their JSON and exit codes; the changes of 0.69.0 to 0.75.0 that changed
  # some are in JSON and exit codes eh-os's tooling does not read. From 0.75.0 on, `ehosctl init`
  # makes an application from ehos_app 0.51.0, on ehos_contract 0.23.0, which the events
  # applications of Stage 17's closing test build on. From 0.68.0 on, `ehosctl server up` keeps the
  # SSH entries of `ssh_from.json`, `ehosctl server allow` adds and removes them, and `up`'s
  # `--ssh-from`, which the server check does not pass (#2218), warns that it is deprecated
  # (EmpoweredHouse/ehos-tools#1413). From 0.67.0 on, `ehosctl init` makes an application from
  # ehos_app 0.46.0, on ehos_contract 0.22.0, which records the client of each call; the cluster
  # test of step 8 of the assistants plan reads it from events-a (#2158). From
  # 0.62.0 on, `ehosctl init` makes an application from ehos_app 0.43.0 or later (0.44.0 from
  # 0.63.0), on ehos_contract 0.21.0 until 0.67.0, which writes the application's assistant
  # document (D-214), and whose domain opens its capabilities to an assistant as listed; Stage
  # 17's closing test deploys its three with it (#2041). From 0.61.0 on, `ehosctl` reads
  # `ehos.bundle/v3` and sends its assistant document to an EHOS that reads it.
  # From 0.59.0 on, `ehosctl init` makes an application from ehos_app 0.42.0, on ehos_contract
  # 0.19.0, whose manifest lists its events, which Stage 17's closing test makes three of (#2016).
  # From 0.56.0 on, `ehosctl landscape --json` gives the events EHOS lists
  # (EmpoweredHouse/ehos-tools#1220), which the cluster test of the landscape compares with the API.
  # From 0.52.0 on, `ehosctl role-bindings bind` takes `--for` and `--reason`
  # (EmpoweredHouse/ehos-tools#1164), which the cluster test of D-203 runs (#1930). From 0.45.0 on, `ehosctl env
  # template service-entry` manages a template's service entries (EmpoweredHouse/ehos-tools#1008),
  # which the cluster test of D-188 runs (#1789). It runs the OpenTofu, Helm and kubectl that
  # .tool-versions names, as v0.37.0 did.
  @pinned_sha256sums """
  232e613211c7c038074d4291c9f2802c4ec84cd8a2eddd71230b32c0146f073f  ehosctl_linux_arm64
  6447e1470db180332638588854334a4d9af52655720ae329cb1bd863f9308c6c  ehosctl_linux_x64
  58ae82edc32e912dd2bbc75c3561a75a45c0041230f050f9bb4bdde062ce839f  ehosctl_macos_arm64
  35f703258374024d5d73b764e1a9ef9a26a9e03af6fa492f99264fbb196b1ca7  ehosctl_macos_x64
  """
  @repository "EmpoweredHouse/ehos-tools"
  @downloads "https://github.com/#{@repository}/releases/download/v#{@version}"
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

  `opts` may give `:plug`, a `Req.Test` plug that answers in GitHub's place, for tests, `:asset`,
  the binary's name, for another machine than this one, and `:pinned`, other lines than those
  pinned here, for tests.
  """
  @spec binary(Path.t(), keyword()) :: {:ok, Path.t()} | {:error, String.t()}
  def binary(dir, opts \\ []) do
    path = Path.join(dir, "ehosctl")

    with {:ok, asset} <- Keyword.get_lazy(opts, :asset, &asset/0) |> asset_name(),
         {:ok, pinned} <- pinned(Keyword.get(opts, :pinned, @pinned_sha256sums), asset) do
      if kept?(path, pinned),
        do: {:ok, path},
        else: fetch(path, asset, pinned, opts)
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
  defp fetch(path, asset, pinned, opts) do
    with {:ok, sums} <- download("SHA256SUMS", opts),
         {:ok, binary} <- download(asset, opts),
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

  # GitHub answers with a redirect to the storage that keeps the file, whose signed address stays
  # out of the log. The body is read in chunks and dropped once it passes the bound.
  defp download(name, opts) do
    {:ok, _apps} = Application.ensure_all_started(:req)

    request =
      [
        url: "#{@downloads}/#{name}",
        retry: :transient,
        receive_timeout: 60_000,
        redirect_log_level: false,
        into: &bounded/2
      ] ++ Keyword.take(opts, [:plug])

    case Req.get(request) do
      {:ok, %Req.Response{status: 200, body: body}} when is_binary(body) ->
        {:ok, body}

      {:ok, %Req.Response{status: 200}} ->
        {:error, "#{name} of v#{@version} is larger than a binary of ehosctl"}

      {:ok, %Req.Response{status: 404}} ->
        {:error, "#{@repository}'s release v#{@version} has no #{name} to download"}

      {:ok, %Req.Response{status: status}} ->
        {:error, "#{name} of v#{@version}: GitHub answered #{status}"}

      {:error, exception} ->
        {:error, "#{name} of v#{@version}: #{Exception.message(exception)}"}
    end
  end

  defp bounded({:data, data}, {request, response}) do
    body = if is_binary(response.body), do: response.body <> data, else: data

    if byte_size(body) > @max_bytes,
      do: {:halt, {request, %{response | body: :too_large}}},
      else: {:cont, {request, %{response | body: body}}}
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
