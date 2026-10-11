defmodule Ehos.Ehosctl do
  @moduledoc """
  `ehosctl`, the binary a developer installs, run by the cluster tests as a person runs it in a
  terminal (Stage 7's closing test, test/cluster/ehosctl_test.exs).

  `binary!/1` is the release's binary for this machine, `ehosctl_<os>_<arch>` of the ehos-tools
  release `version/0` names, downloaded through GitHub's API with the token in
  `EHOSCTL_RELEASE_TOKEN` and checked against the release's `SHA256SUMS` and against the SHA-256
  pinned here for it; `EHOSCTL_TEST_BINARY`
  names a binary to run instead, built by hand before the release exists.

  Each person runs it in a terminal of their own (`terminal!/3`): its configuration and its
  sign-in in a directory of the test's, the sign-in's refresh token in a file there rather than
  the system's keychain (`EHOSCTL_TOKEN_STORE=file`), the binary unpacked there too rather than in
  the user's application data (`EHOSCTL_INSTALL_DIR`), the cluster's CA trusted
  (`EHOSCTL_CA_FILE`), no notice of a newer release, and a browser of the test's: an `xdg-open`,
  and an `open` for macOS, first on its `PATH`, which write the address they are given to a file.
  `login!/4` plays the browser's part from that address over HTTP (`Ehos.ClusterBrowser`).

  Nothing here prints a credential, a code, a password or a sign-in link: a failure message can
  reach CI's log, so what `ehosctl` printed is shown through `shown/1`, and `login`'s output, which
  holds the sign-in's address, not at all.
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  import Ehos.ClusterBrowser
  import Ehos.ClusterCase, only: [ca_file: 0]
  import ExUnit.Assertions, only: [flunk: 1]

  alias Ehos.Dev.Cluster
  alias Ehos.Dev.ServerCheck

  # The release the test runs, in one place: the one the stage closes with.
  @version "0.3.0"

  # The SHA-256 of each binary of that release the test may download, as the release's SHA256SUMS
  # lists them (`<sha256>  <asset>`, a line each), copied from it once it is tagged. SHA256SUMS
  # comes from the same release as the binary, so it says the download is whole, not that it is
  # the build pinned here: a release replaced since is refused. A download is refused while its
  # asset has no line here; EHOSCTL_TEST_BINARY needs none. Copied from v0.3.0 on 11 October 2026.
  @pinned_sha256sums """
  db00d85cdfb4c885321519b5f03b53ba0cfcb5899a73e4b7ae0c774f338f8bcb  ehosctl_linux_arm64
  18af1e583251e24b0beda7f90836f574d3a8331255a3dae94183c4df0e09636d  ehosctl_linux_x64
  0efbf2d20737ef57b1ea4bc8f2ea294e9fe0d91762e5ab7db623e5c811d90542  ehosctl_macos_arm64
  615997b8e6fbd0582da4498377c7de253f68f626de7904a986b90498e62ca03a  ehosctl_macos_x64
  """
  @repository "EmpoweredHouse/ehos-tools"
  @api "https://api.github.com/repos/#{@repository}"

  # How long a login waits for its browser, and for its own exit once the browser came back: the
  # binary's first run unpacks it, which takes seconds.
  @opened_seconds 60
  @login_ms 120_000

  @typedoc "A person's terminal: the binary, the directory it runs in, and its environment."
  @type terminal :: %{
          binary: Path.t(),
          dir: Path.t(),
          opened: Path.t(),
          env: [{String.t(), String.t() | nil}]
        }

  @doc "The version of `ehosctl` the test runs."
  @spec version() :: String.t()
  def version, do: @version

  @doc """
  The binary to run, executable, in `dir`: the one `EHOSCTL_TEST_BINARY` names, or the release's
  for this machine, downloaded and checked against `SHA256SUMS`.
  """
  @spec binary!(Path.t()) :: Path.t()
  def binary!(dir) do
    case System.get_env("EHOSCTL_TEST_BINARY", "") do
      "" ->
        download!(dir)

      path ->
        path = Path.expand(path)

        if match?({:ok, %File.Stat{type: :regular}}, File.stat(path)),
          do: path,
          else: flunk("EHOSCTL_TEST_BINARY, #{path}, is not a file")
    end
  end

  @doc """
  Takes the token `EHOSCTL_RELEASE_TOKEN` holds out of the process's environment, keeping it for
  `binary!/1` alone. test/test_helper.exs calls it before any test runs, so no process a test
  starts (kubectl, docker, `mix`, `ehosctl` and what they run) inherits the token.
  """
  @spec take_release_token() :: :ok
  def take_release_token do
    :persistent_term.put(
      {__MODULE__, :release_token},
      System.get_env("EHOSCTL_RELEASE_TOKEN", "")
    )

    System.delete_env("EHOSCTL_RELEASE_TOKEN")
  end

  defp download!(dir) do
    asset = asset()

    pinned =
      sum(@pinned_sha256sums, asset) ||
        flunk(
          "Ehos.Ehosctl pins no SHA-256 for #{asset} of v#{@version} (@pinned_sha256sums): " <>
            "copy its line from the release's SHA256SUMS, or set EHOSCTL_TEST_BINARY to a " <>
            "binary to run instead"
        )

    token =
      case :persistent_term.get({__MODULE__, :release_token}, "") do
        "" ->
          flunk(
            "EHOSCTL_RELEASE_TOKEN is not set: it is a GitHub token that reads #{@repository}'s " <>
              "releases, or set EHOSCTL_TEST_BINARY to an ehosctl binary to run instead"
          )

        token ->
          token
      end

    assets =
      case github(token, "#{@api}/releases/tags/v#{@version}", []) do
        %Req.Response{status: 200, body: %{"assets" => assets}} ->
          assets

        %Req.Response{status: status} ->
          flunk("#{@repository}'s release v#{@version} was not found: GitHub answered #{status}")
      end

    sums = download_asset!(token, assets, "SHA256SUMS")
    binary = download_asset!(token, assets, asset)

    expected = sum(sums, asset) || flunk("SHA256SUMS of v#{@version} names no #{asset}")

    actual = :sha256 |> :crypto.hash(binary) |> Base.encode16(case: :lower)

    if actual != expected,
      do: flunk("#{asset} of v#{@version} is not the one SHA256SUMS names: #{actual}")

    if actual != pinned,
      do: flunk("#{asset} of v#{@version} is not the build Ehos.Ehosctl pins: #{actual}")

    path = Path.join(dir, "ehosctl")
    File.write!(path, binary)
    File.chmod!(path, 0o700)
    path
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

  defp download_asset!(token, assets, name) do
    url =
      Enum.find_value(assets, fn asset -> asset["name"] == name && asset["url"] end) ||
        flunk("#{@repository}'s release v#{@version} has no #{name}")

    # The API answers with a redirect to the file's storage, which Req follows without the token:
    # it sends credentials on a redirect to the same host only.
    case github(token, url, headers: [{"accept", "application/octet-stream"}], decode_body: false) do
      %Req.Response{status: 200, body: body} when is_binary(body) -> body
      %Req.Response{status: status} -> flunk("#{name} of v#{@version}: GitHub answered #{status}")
    end
  end

  defp github(token, url, opts) do
    headers = [{"x-github-api-version", "2022-11-28"} | Keyword.get(opts, :headers, [])]

    Req.get!(
      url,
      [auth: {:bearer, token}, headers: headers, retry: :transient, receive_timeout: 60_000] ++
        Keyword.drop(opts, [:headers])
    )
  end

  # The release's name for this machine's binary.
  defp asset do
    os =
      case :os.type() do
        {:unix, :darwin} -> "macos"
        {:unix, :linux} -> "linux"
        other -> flunk("ehosctl is released for macOS and Linux, not #{inspect(other)}")
      end

    architecture = :erlang.system_info(:system_architecture) |> to_string()
    arch = if String.starts_with?(architecture, ["aarch64", "arm64"]), do: "arm64", else: "x64"
    "ehosctl_#{os}_#{arch}"
  end

  @doc """
  A terminal of `name`'s in `root`, running `binary`: see the module's documentation. Its
  directories are the user's alone, as `ehosctl` asks of the directories it keeps a sign-in in.
  """
  @spec terminal!(Path.t(), String.t(), Path.t()) :: terminal()
  def terminal!(root, name, binary) do
    dir = Path.join(root, name)
    [config, state, browser] = for sub <- ~w(config state browser), do: Path.join(dir, sub)

    # Where the binary unpacks itself: Burrito unpacks into `<dir>/.burrito/ehosctl_erts-<erts>_
    # <version>` and runs what is there when it exists, so in the user's own application data a
    # binary checked against SHA256SUMS could run another build of the same version unpacked
    # before, and its first run would remove the user's other unpacked versions. The test's own
    # directory is new each run, and shared by its terminals, so the binary unpacks once.
    runtime = Path.join(root, "runtime")

    for path <- [runtime, dir, config, state, browser] do
      File.mkdir_p!(path)
      File.chmod!(path, 0o700)
    end

    opened = Path.join(browser, "opened")

    # The browser `ehosctl login` opens: `xdg-open` on Linux, `open` on macOS (Ehosctl.Browser).
    # It is given the address and returns at once, as a browser's opener does.
    for opener <- ~w(xdg-open open) do
      path = Path.join(browser, opener)
      File.write!(path, ~s(#!/bin/sh\nprintf '%s\\n' "$1" >> "$EHOSCTL_TEST_OPENED"\n))
      File.chmod!(path, 0o700)
    end

    %{
      binary: binary,
      dir: dir,
      opened: opened,
      env: [
        {"PATH", browser <> ":" <> System.get_env("PATH", "")},
        {"EHOSCTL_TEST_OPENED", opened},
        {"EHOSCTL_CONFIG_DIR", config},
        {"EHOSCTL_STATE_DIR", state},
        {"EHOSCTL_TOKEN_STORE", "file"},
        {"EHOSCTL_CA_FILE", Path.expand(ca_file())},
        {"EHOSCTL_NO_UPDATE_NOTICE", "1"},
        {"EHOSCTL_INSTALL_DIR", runtime},
        # The terminal's own choice of installation is its configuration's, and no token of the
        # job's reaches the binary or what it runs (the release's is out of the environment
        # already, take_release_token/0).
        {"EHOSCTL_INSTALLATION", nil},
        {"EHOSCTL_TEST_BINARY", nil},
        {"GITHUB_TOKEN", nil},
        {"GH_TOKEN", nil},
        {"MISE_GITHUB_TOKEN", nil}
      ]
    }
  end

  @doc """
  Runs `ehosctl` with `args` in `terminal`, in its directory or `cd:`, and returns its exit status
  and what it printed, stdout and stderr together.
  """
  @spec run(terminal(), [String.t()], keyword()) :: {non_neg_integer(), String.t()}
  def run(terminal, args, opts \\ []) do
    {output, status} =
      System.cmd(terminal.binary, args,
        env: terminal.env,
        cd: Keyword.get(opts, :cd, terminal.dir),
        stderr_to_stdout: true
      )

    {status, output}
  end

  @doc """
  Runs `ehosctl` with `args` and `--json`, and returns the JSON document it printed; fails the
  test, with what it printed (`shown/1`), unless it exits 0.
  """
  @spec json!(terminal(), [String.t()]) :: map()
  def json!(terminal, args) do
    case run(terminal, args ++ ["--json"]) do
      {0, output} ->
        case json(output) do
          %{} = printed -> printed
          nil -> flunk("ehosctl #{hd(args)} printed no JSON:\n#{shown(output)}")
        end

      {status, output} ->
        flunk("ehosctl #{hd(args)} exited #{status}:\n#{shown(output)}")
    end
  end

  @doc """
  The JSON object `ehosctl` printed under `--json`: the last line of its output that is one, since
  stderr's lines come before it. `nil` when there is none.
  """
  @spec json(String.t()) :: map() | nil
  def json(output) do
    output
    |> String.split("\n", trim: true)
    |> Enum.reverse()
    |> Enum.find_value(fn line ->
      case Jason.decode(line) do
        {:ok, %{} = object} -> object
        _other -> nil
      end
    end)
  end

  @doc """
  What `ehosctl` printed, made safe for a CI log as a console script's output is
  (`Ehos.Dev.ServerCheck.redact/1`): credentials, sign-in links and addresses with a query taken
  out.
  """
  @spec shown(String.t()) :: String.t()
  def shown(output), do: ServerCheck.redact(output)

  @doc """
  Signs `person` (`email`, `password`) in to the installation at `url` with `ehosctl login` in
  `terminal`, playing the browser's part: the address `ehosctl` opens, EHOS's log-in page, the
  password typed there, EHOS's page returning to the terminal's request, and the redirect to the
  terminal's loopback address (D-89). Returns what `login` printed under `--json`.
  """
  @spec login!(terminal(), String.t(), %{required(String.t()) => String.t()}) :: map()
  def login!(terminal, url, person) do
    port = open(terminal, ["login", url, "--json"])
    {:os_pid, os_pid} = Port.info(port, :os_pid)

    try do
      authorize = opened!(terminal, port)
      sign_in!(authorize, person)

      case collect(port, "") do
        # Its output holds the address it opened: only its JSON is read, and nothing is shown.
        {0, output} -> printed!(json(output))
        {status, _output} -> flunk("ehosctl login exited #{status}")
      end
    after
      # Still waiting for its browser when the test failed: it is not left behind. The port's
      # process is Burrito's wrapper, which runs the BEAM as its child, and the BEAM holds the
      # loopback listener, for five minutes; so the wrapper's children are ended first, then the
      # wrapper, while it still has them, and the port last. Closing the port alone ends neither.
      # A machine without `pkill` ends only the wrapper, rather than hide the test's own failure.
      if Port.info(port) do
        pid = Integer.to_string(os_pid)

        :ok = end_children(pid)
        {_output, _status} = System.cmd("kill", ["-TERM", pid], stderr_to_stdout: true)
        Port.close(port)
      end
    end
  end

  defp end_children(pid) do
    case System.find_executable("pkill") do
      nil ->
        :ok

      pkill ->
        {_output, _status} = System.cmd(pkill, ["-TERM", "-P", pid], stderr_to_stdout: true)
        :ok
    end
  end

  defp printed!(%{} = printed), do: printed
  defp printed!(nil), do: flunk("ehosctl login printed no JSON")

  defp open(terminal, args) do
    env =
      for {name, value} <- terminal.env,
          do: {String.to_charlist(name), if(value, do: String.to_charlist(value), else: false)}

    Port.open({:spawn_executable, String.to_charlist(terminal.binary)}, [
      :binary,
      :exit_status,
      :stderr_to_stdout,
      args: args,
      env: env,
      cd: String.to_charlist(terminal.dir)
    ])
  end

  # The address `ehosctl login` handed its browser, once it has.
  defp opened!(terminal, port) do
    Enum.find_value(1..(@opened_seconds * 2), fn attempt ->
      if attempt > 1, do: Process.sleep(500)

      receive do
        {^port, {:exit_status, status}} ->
          flunk(
            "ehosctl login exited #{status} before it opened a browser:\n" <>
              shown(drain(port, ""))
          )
      after
        0 -> :waiting
      end

      case File.read(terminal.opened) do
        {:ok, text} -> text |> String.split("\n", trim: true) |> List.last()
        {:error, _none_yet} -> nil
      end
    end) || flunk("ehosctl login opened no browser within #{@opened_seconds} s")
  end

  # What a port that has exited printed, from the messages it left.
  defp drain(port, seen) do
    receive do
      {^port, {:data, data}} -> drain(port, seen <> data)
    after
      0 -> seen
    end
  end

  defp collect(port, seen) do
    receive do
      {^port, {:data, data}} -> collect(port, seen <> data)
      {^port, {:exit_status, status}} -> {status, seen}
    after
      @login_ms -> flunk("ehosctl login did not end within #{div(@login_ms, 1000)} s")
    end
  end

  # The browser's part of a terminal's sign-in (D-89). Each step is a navigation of its own, and a
  # failure says where it went, never the address.
  defp sign_in!(authorize, %{"email" => email, "password" => password}) do
    host = Cluster.host()

    expect!(
      URI.parse(authorize).host == host and URI.parse(authorize).path == "/oauth/authorize",
      "ehosctl opened another address than EHOS's authorization endpoint"
    )

    # Nobody is signed in to EHOS in this browser: it is sent to EHOS's log-in page.
    {jar, log_in} = redirected!(%{}, authorize, "/people/log-in", "the terminal's request")
    {jar, page} = page!(jar, log_in, "EHOS's log-in page")

    # D-89: the page is the terminal's consent, and says which terminal asks.
    expect!(
      String.contains?(page.body, ~s(id="terminal-sign-in")),
      "EHOS's log-in page did not say that a terminal asks to sign in"
    )

    {jar, logged_in} =
      post_form(jar, host, "/people/log-in", [
        {"_csrf_token", csrf!(page, "EHOS's log-in page")},
        {"person[email]", email},
        {"person[password]", password}
      ])

    {jar, continue} =
      redirect_to!(jar, logged_in, "/oauth/authorize/continue", "logging in with the password")

    # A page that makes the request again as a navigation of its own (SignInController.continue/2).
    {jar, returning} = page!(jar, continue, "EHOS's returning page")
    again = refresh!(returning, host, "EHOS's returning page")
    {_jar, callback} = redirected!(jar, again, "/callback", "the request made again")

    expect!(
      match?(%URI{scheme: "http", host: "127.0.0.1"}, URI.parse(callback)),
      "EHOS sent the browser elsewhere than the terminal's loopback address"
    )

    # ehosctl exchanges the code before it answers the browser.
    case Req.get(callback, redirect: false, retry: false, receive_timeout: 60_000) do
      {:ok, %Req.Response{status: 200}} ->
        :ok

      {:ok, %Req.Response{status: status}} ->
        flunk("ehosctl's loopback address answered #{status}")

      {:error, exception} ->
        flunk("ehosctl's loopback address: #{inspect(exception.__struct__)}")
    end
  end

  # A navigation to `url` answered by a page.
  defp page!(jar, url, what) do
    {jar, page} = navigate(jar, url)
    expect!(page.status == 200, "#{what} answered #{page.status}")
    {jar, page}
  end

  # A navigation to `url` that redirects to `path`: the jar and where it redirects.
  defp redirected!(jar, url, path, what) do
    {jar, response} = navigate(jar, url)
    redirect_to!(jar, response, path, what)
  end

  defp redirect_to!(jar, response, path, what) do
    expect!(response.status in [302, 303], "#{what} answered #{response.status}, not a redirect")
    to = location(response, Cluster.host())
    expect!(URI.parse(to).path == path, "#{what} was sent elsewhere than #{path}")
    {jar, to}
  end

  defp expect!(true, _message), do: :ok
  defp expect!(false, message), do: flunk(message)
end
