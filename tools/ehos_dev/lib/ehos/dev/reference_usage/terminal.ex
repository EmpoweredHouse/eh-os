defmodule Ehos.Dev.ReferenceUsage.Terminal do
  @moduledoc """
  A person's terminal running the pinned `ehosctl`, for the scenario of `Ehos.Dev.ReferenceUsage`:
  everything a person deploys, promotes, approves or opens there goes through EHOS's API as
  `ehosctl` sends it, decided and recorded as for any person.

  Each terminal keeps its configuration, its sign-in and its unpacked binary in a directory of its
  own, the refresh token in a file there rather than the system's keychain, trusts the cluster's
  CA, and has a browser of its own: an `open` and an `xdg-open` first on its `PATH` that write the
  address they are given to a file. `login!/3` plays the browser from that address, with the
  person's password (D-89), as the cluster tests of `ehosctl` do.

  Nothing here prints a credential, a code, a password or a sign-in link: what `ehosctl` printed
  is shown only through `Ehos.Dev.ServerCheck.redact/1`.
  """

  alias Ehos.Dev.ReferenceUsage.Browser
  alias Ehos.Dev.ServerCheck

  @opened_seconds 60
  @login_ms 120_000
  # The longest any command of the scenario may take; a deployment waits for its rollout.
  @run_ms 900_000

  @typedoc "A person's terminal: the binary, its directory, where its browser writes, its env."
  @type t :: %{
          binary: Path.t(),
          dir: Path.t(),
          opened: Path.t(),
          env: [{String.t(), String.t() | nil}]
        }

  @doc "A terminal of `name`'s under `root`, running `binary`, trusting `ca_file`."
  @spec new(Path.t(), String.t(), Path.t(), Path.t()) :: t()
  # The directories are the run's own, under the system's temporary directory.
  # sobelow_skip ["Traversal.FileModule"]
  def new(root, name, binary, ca_file) do
    dir = Path.join(root, name)
    [config, state, browser] = for sub <- ~w(config state browser), do: Path.join(dir, sub)
    runtime = Path.join(root, "runtime")

    for path <- [runtime, dir, config, state, browser] do
      File.mkdir_p!(path)
      File.chmod!(path, 0o700)
    end

    opened = Path.join(browser, "opened")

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
        {"EHOSCTL_CA_FILE", Path.expand(ca_file)},
        {"EHOSCTL_NO_UPDATE_NOTICE", "1"},
        {"EHOSCTL_INSTALL_DIR", runtime},
        {"EHOSCTL_INSTALLATION", nil},
        {"GITHUB_TOKEN", nil},
        {"GH_TOKEN", nil}
      ]
    }
  end

  @doc """
  Runs `ehosctl` with `args`: its exit status and what it printed, stdout and stderr. Raises, after
  it stops it, when it is still running after `timeout` milliseconds, 15 minutes by default.
  """
  @spec run(t(), [String.t()], pos_integer()) :: {non_neg_integer(), String.t()}
  def run(terminal, args, timeout \\ @run_ms) do
    port = open(terminal, args)
    deadline = System.monotonic_time(:millisecond) + timeout

    case gather(port, [], deadline) do
      {:exited, status, output} ->
        {status, output}

      :timeout ->
        stop(port, "-KILL")

        raise "ehosctl #{Enum.join(Enum.take(args, 2), " ")} did not end within " <>
                "#{div(timeout, 1000)} s"
    end
  end

  defp gather(port, output, deadline) do
    left = max(deadline - System.monotonic_time(:millisecond), 0)

    receive do
      {^port, {:data, data}} -> gather(port, [output | data], deadline)
      {^port, {:exit_status, status}} -> {:exited, status, IO.iodata_to_binary(output)}
    after
      left -> :timeout
    end
  end

  # Stops the program of `port` and its own programs, and takes what the port still sends out of
  # the caller's mailbox. The program can end by itself while it is stopped, which closes the port.
  # sobelow_skip ["CI.System"]
  defp stop(port, signal) do
    _stopped =
      with {:os_pid, os_pid} <- Port.info(port, :os_pid) do
        pid = Integer.to_string(os_pid)
        _ = System.cmd("pkill", [signal, "-P", pid], stderr_to_stdout: true)
        _ = System.cmd("kill", [signal, pid], stderr_to_stdout: true)
        close(port)
      end

    flush(port)
  end

  defp close(port) do
    Port.close(port)
  rescue
    ArgumentError -> :ok
  end

  defp flush(port) do
    receive do
      {^port, _message} -> flush(port)
    after
      0 -> :ok
    end
  end

  @doc """
  Runs `ehosctl` with `args` and `--json`, and returns the JSON object it printed last; raises,
  with what it printed made safe, unless it exits 0.
  """
  @spec json!(t(), [String.t()]) :: map()
  def json!(terminal, args) do
    case run(terminal, args ++ ["--json"]) do
      {0, output} ->
        printed!(json(output), hd(args), output)

      {status, output} ->
        raise "ehosctl #{Enum.join(Enum.take(args, 2), " ")} exited #{status}:\n#{shown(output)}"
    end
  end

  defp printed!(%{} = printed, _command, _output), do: printed

  defp printed!(nil, command, output),
    do: raise("ehosctl #{command} printed no JSON:\n#{shown(output)}")

  @doc "The last line of `output` that is a JSON object, or `nil`."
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

  @doc "What `ehosctl` printed, without credentials, sign-in links or queries."
  @spec shown(String.t()) :: String.t()
  def shown(output), do: ServerCheck.redact(output)

  @doc """
  Signs the person `email` in with `password` to the installation at `url` with `ehosctl login`,
  playing the browser's part with `browser`.
  """
  @spec login!(t(), Browser.t(), String.t(), String.t(), String.t()) :: :ok
  def login!(terminal, browser, url, email, password) do
    port = open(terminal, ["login", url, "--json"])

    try do
      authorize = opened!(terminal, port)
      sign_in!(browser, authorize, email, password)

      case collect(port, "") do
        {0, _output} -> :ok
        {status, _output} -> raise "ehosctl login exited #{status}"
      end
    after
      stop(port, "-TERM")
    end
  end

  # sobelow_skip ["CI.System"]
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

  # The file the terminal's own browser writes, in the run's directory.
  # sobelow_skip ["Traversal.FileModule"]
  defp opened!(terminal, port) do
    Enum.find_value(1..(@opened_seconds * 2), fn attempt ->
      if attempt > 1, do: Process.sleep(500)

      receive do
        {^port, {:exit_status, status}} ->
          raise "ehosctl login exited #{status} before it opened a browser"
      after
        0 -> :waiting
      end

      case File.read(terminal.opened) do
        {:ok, text} -> text |> String.split("\n", trim: true) |> List.last()
        {:error, _none_yet} -> nil
      end
    end) || raise "ehosctl login opened no browser within #{@opened_seconds} s"
  end

  defp collect(port, seen) do
    receive do
      {^port, {:data, data}} -> collect(port, seen <> data)
      {^port, {:exit_status, status}} -> {status, seen}
    after
      @login_ms -> raise "ehosctl login did not end within #{div(@login_ms, 1000)} s"
    end
  end

  # The browser's part of a terminal's sign-in (D-89): the log-in page, the password, the page that
  # makes the request again, and the redirect to the terminal's loopback address.
  defp sign_in!(browser, authorize, email, password) do
    host = URI.parse(authorize).host
    {jar, sent} = Browser.navigate!(browser, %{}, authorize)
    log_in = redirect!(sent, host, "/people/log-in", "the terminal's request")
    {jar, logged_in} = Browser.log_in!(browser, jar, log_in, email, password)
    continue = redirect!(logged_in, host, "/oauth/authorize/continue", "the log-in")
    {jar, returning} = Browser.navigate!(browser, jar, continue)
    again = Browser.refresh!(returning, host, "EHOS's returning page")
    {_jar, back} = Browser.navigate!(browser, jar, again)
    callback = redirect!(back, host, "/callback", "the request made again")

    case Req.get(callback, redirect: false, retry: false, receive_timeout: 60_000) do
      {:ok, %Req.Response{status: 200}} ->
        :ok

      {:ok, %Req.Response{status: status}} ->
        raise "ehosctl's loopback address answered #{status}"

      {:error, exception} ->
        raise "ehosctl's loopback address: #{Browser.failure(exception)}"
    end
  end

  defp redirect!(response, host, path, what) do
    if response.status not in [302, 303], do: raise("#{what} answered #{response.status}")
    to = Browser.location!(response, host)
    if URI.parse(to).path != path, do: raise("#{what} was sent elsewhere than #{path}")
    to
  end
end
