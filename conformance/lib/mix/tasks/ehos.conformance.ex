defmodule Mix.Tasks.Ehos.Conformance do
  @shortdoc "Runs the OpenID Foundation's conformance suite against EHOS (D-66)"

  @moduledoc """
  Runs the OpenID Foundation's conformance suite against a conformance build of EHOS, as Stage 9's
  gate 3 asks (D-66, D-71), and fails unless every module passes, apart from the failures and
  skips named in `conformance/expected-failures.json` and `conformance/expected-skips.json`, and
  unless each of those happens.

      $ mix ehos.conformance
      $ mix ehos.conformance --keep    # leaves the suite running, at https://localhost.emobix.co.uk:8443

  It runs with `MIX_ENV=conformance`, the one build whose two clients may omit PKCE, and:

    1. makes a certificate for `host.docker.internal` and a fresh `ehos_conformance` database,
       seeded by `Ehos.Conformance.Seed`, then serves EHOS at `https://host.docker.internal:4443`;
    2. starts the suite from `conformance/docker-compose.yml`, its images pinned by digest;
    3. fetches the suite's own runner, `scripts/run-test-plan.py`, at the commit its images were
       released from, checked against each file's SHA-256, with its Python packages pinned by hash
       (`conformance/requirements.txt`) in a virtual environment of its own;
    4. runs the Basic OP modules in `oidcc-test-plan` with `private_key_jwt`, and the Config OP
       plan, and keeps the suite's exported results under `_build/conformance-run/results`.

  It needs Docker and `python3`; the PostgreSQL of `docker compose up` (`mix setup`).
  """

  use Mix.Task
  use Boundary, classify_to: Ehos

  alias Ehos.Conformance.Seed

  # release-v5.3.1, the tag of the images conformance/docker-compose.yml pins.
  @commit "440eec8bac7b12b7389d7ca9cbc459b53507a443"
  @scripts %{
    "run-test-plan.py" => "2abe903a8458efabda79e19dcb8f2be08a158fbe65d9e9169f1d6140fa36820e",
    "conformance.py" => "660214cc6ca9b3c09297f61908a575db7b1552e8f44eecd5740d1c27fa2cfca8",
    "test_plan_parser.py" => "2b00870b2dc46f1d44d047c715c0ef6978f24ece97a4a9d3b48ceeea8d01830f"
  }

  # D-66: the Basic OP modules, in the suite's generic plan with private_key_jwt, and Config OP.
  @plans [
    "oidcc-test-plan[client_auth_type=private_key_jwt][response_type=code]" <>
      "[response_mode=default][client_registration=static_client]",
    "oidcc-config-certification-test-plan"
  ]

  @suite "https://localhost.emobix.co.uk:8443/"
  @compose ["compose", "--file", "conformance/docker-compose.yml"]
  # The suite starts in about a minute; a cold image pull takes longer, before this counts.
  @ready_seconds 300

  @impl Mix.Task
  def run(args) do
    {opts, _rest} = OptionParser.parse!(args, strict: [keep: :boolean])

    if Mix.env() != :conformance,
      do: Mix.raise("mix ehos.conformance runs only with MIX_ENV=conformance")

    dir = Application.fetch_env!(:ehos, Ehos.Conformance) |> Keyword.fetch!(:dir)

    # A run starts from nothing, so its directory is emptied: config/conformance.exs's, no other.
    if Path.basename(dir) != "conformance-run",
      do: Mix.raise("The conformance run's directory is _build/conformance-run, not #{dir}")

    _removed = File.rm_rf!(dir)
    File.mkdir_p!(Path.join(dir, "results"))

    Mix.Task.run("phx.gen.cert", [
      "-o",
      Path.join(dir, "ehos"),
      "host.docker.internal",
      "localhost"
    ])

    Mix.Task.run("ecto.drop", ["--quiet", "--force-drop"])
    Mix.Task.run("ecto.create", ["--quiet"])
    Mix.Task.run("ecto.migrate", ["--quiet"])
    Mix.Task.run("app.start")
    :ok = Seed.run(dir)

    python = runner(dir)

    up!()

    status =
      try do
        ready!()
        suite(python, dir)
      after
        if opts[:keep],
          do:
            Mix.shell().info("The suite keeps running: docker #{Enum.join(@compose, " ")} down"),
          else: cmd!("docker", @compose ++ ["down", "--volumes"])
      end

    if status != 0, do: Mix.raise("The conformance suite failed: see its output above")
  end

  # The suite's scripts at @commit, each checked, and a virtual environment for them.
  defp runner(dir) do
    scripts = Path.join(dir, "scripts")
    # The runner reads clients' mTLS certificates from here; EHOS's clients use none.
    File.mkdir_p!(Path.join(scripts, "certs-keys"))

    for {name, sha256} <- @scripts do
      url = "https://gitlab.com/openid/conformance-suite/-/raw/#{@commit}/scripts/#{name}"
      body = Req.get!(url, retry: :transient, receive_timeout: 60_000).body

      if Base.encode16(:crypto.hash(:sha256, body), case: :lower) != sha256,
        do: Mix.raise("#{name} at #{@commit} is not the file this task pins")

      File.write!(Path.join(scripts, name), body)
    end

    venv = Path.join(dir, "venv")
    cmd!("python3", ["-m", "venv", venv])
    python = Path.join([venv, "bin", "python"])

    cmd!(python, [
      "-m",
      "pip",
      "install",
      "--quiet",
      "--require-hashes",
      "--only-binary=:all:",
      "-r",
      "conformance/requirements.txt"
    ])

    python
  end

  # The suite answers once its server has started behind nginx; its certificate is its own.
  defp ready!(deadline \\ System.monotonic_time(:second) + @ready_seconds) do
    response =
      Req.get(@suite <> "api/runner/available",
        retry: false,
        receive_timeout: 5_000,
        connect_options: [transport_opts: [verify: :verify_none]]
      )

    cond do
      match?({:ok, %{status: 200}}, response) ->
        :ok

      System.monotonic_time(:second) > deadline ->
        Mix.raise("The conformance suite did not start within #{@ready_seconds} seconds")

      true ->
        Process.sleep(2_000)
        ready!(deadline)
    end
  end

  defp suite(python, dir) do
    config = Path.join(dir, "suite.json")

    args =
      [
        Path.join([dir, "scripts", "run-test-plan.py"]),
        "--no-parallel",
        "--verbose",
        "--expected-failures-file",
        Path.expand("conformance/expected-failures.json"),
        "--expected-skips-file",
        Path.expand("conformance/expected-skips.json"),
        "--export-dir",
        Path.join(dir, "results")
      ] ++ Enum.flat_map(@plans, &[&1, config])

    {_output, status} =
      System.cmd(python, args,
        env: [
          {"CONFORMANCE_SERVER", @suite},
          {"CONFORMANCE_SERVER_MTLS", "https://localhost.emobix.co.uk:8444/"},
          # The suite's own certificate is self-signed, and its dev profile asks for no token.
          {"CONFORMANCE_DEV_MODE", "1"}
        ],
        into: IO.stream(),
        stderr_to_stdout: true
      )

    status
  end

  # A start that failed half way is taken down, and its own failure is the one reported.
  defp up! do
    case System.cmd("docker", @compose ++ ["up", "--detach"],
           into: IO.stream(),
           stderr_to_stdout: true
         ) do
      {_output, 0} ->
        :ok

      {_output, status} ->
        _ = System.cmd("docker", @compose ++ ["down", "--volumes"], stderr_to_stdout: true)
        Mix.raise("docker #{Enum.join(@compose, " ")} up exited with #{status}")
    end
  end

  defp cmd!(command, args) do
    case System.cmd(command, args, into: IO.stream(), stderr_to_stdout: true) do
      {_output, 0} -> :ok
      {_output, status} -> Mix.raise("#{command} #{Enum.join(args, " ")} exited with #{status}")
    end
  end
end
