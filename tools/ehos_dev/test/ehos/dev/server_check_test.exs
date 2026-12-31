defmodule Ehos.Dev.ServerCheckTest do
  # Every program and request goes through the runner and the functions given as options, which
  # answer as a server with EHOS installed would; the fakes keep their state in the test's own
  # process, where the run calls them.
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.Dev.ClockMock
  alias Ehos.Dev.CommandRunnerMock
  alias Ehos.Dev.Ehosctl
  alias Ehos.Dev.EnvironmentMock
  alias Ehos.Dev.PortProbeMock
  alias Ehos.Dev.ServerCheck
  alias EhosPlatform.Server.Provider

  doctest ServerCheck

  setup :verify_on_exit!

  @moduletag :tmp_dir

  @digest "sha256:" <> String.duplicate("ab", 32)
  @address "203.0.113.7"
  @host "ehos.203-0-113-7.sslip.io"
  @ehos_image "ghcr.io/empoweredhouse/ehos@" <> @digest
  # The labels the governance Deployment selects its pods by, as it says them and as `-l` reads
  # them.
  @labels ~s({"app.kubernetes.io/instance":"ehos","app.kubernetes.io/component":"governance"})
  @selector "app.kubernetes.io/component=governance,app.kubernetes.io/instance=ehos"
  # G-23's target, the ingress controller's pod, whichever namespace it runs in.
  @pod_address [
    "get",
    "pod",
    "--all-namespaces",
    "--field-selector=status.phase=Running",
    "-l",
    "app.kubernetes.io/name=traefik",
    "-o",
    "jsonpath={.items[0].status.podIP}"
  ]

  # Every node port of every Service, which the firewall must close.
  @node_ports [
    "get",
    "service",
    "--all-namespaces",
    "-o",
    ~S'jsonpath={.items[*].spec.ports[?(@.protocol=="TCP")].nodePort}'
  ]

  setup %{tmp_dir: tmp_dir} do
    home = Path.join(tmp_dir, "ehos")
    dir = Path.join(home, "check")
    test_pid = self()
    Process.put(:boot, "boot-1")
    Process.put(:governance, :up)

    opts = [
      version: "0.5.0",
      home: home,
      provider: "oci",
      ssh_key: Path.join(tmp_dir, "id_ed25519"),
      runner: CommandRunnerMock,
      # Time passes only when the run sleeps, and a second as each step starts: what a test reads
      # of it does not depend on how often the run looks at the clock.
      sleep: &advance/1,
      platform_clock: ClockMock,
      clock: fn -> Process.get(:now, 0) end,
      progress: fn _step -> advance(1_000) end,
      ehosctl: fn args ->
        send(test_pid, {:ehosctl, args})
        ehosctl(dir, args)
      end,
      remote: &remote/2,
      http: &http/1,
      port_probe: PortProbeMock
    ]

    mock_sleep()
    mock_cluster()
    mock_firewall()

    %{opts: opts, dir: dir}
  end

  describe "run/1" do
    # D-126: the ehosctl eh-os pins may predate ehos-tools#343 and choose Oracle for a run that
    # names no provider, so the check refuses one before it runs anything.
    test "refuses a run on no provider, or one it does not know, before running anything", %{
      opts: opts
    } do
      for provider <- [nil, "", "oracle"] do
        assert_raise ArgumentError, ~r/names its provider/, fn ->
          ServerCheck.run(Keyword.put(opts, :provider, provider))
        end
      end

      refute_received {:ehosctl, _args}
    end

    test "makes the server, installs EHOS, deploys ledger and runs every check, each timed",
         %{opts: opts, dir: dir} do
      assert {:ok, steps} = ServerCheck.run(opts)

      assert Enum.map(steps, &{&1.id, &1.outcome}) == [
               {"doctor", :passed},
               {"server", :passed},
               {"tunnel", :passed},
               {"status", :passed},
               {"install", :passed},
               {"firewall", :passed},
               {"deploy", :passed},
               {"serving", :passed},
               {"governance_down", :passed},
               {"g23", :passed},
               {"restart", :passed}
             ]

      assert Enum.all?(steps, &(is_integer(&1.ms) and &1.ms > 0))

      # ehosctl, as an operator runs it: the installation `check`, made from the release's
      # modules and never replaced, and EHOS by version.
      assert_received {:ehosctl, ["doctor"]}

      assert_received {:ehosctl,
                       [
                         "server",
                         "up",
                         "--installation",
                         "check",
                         "--version",
                         "0.5.0",
                         "--provider",
                         "oci",
                         "--ssh-key",
                         _key
                       ]}

      # The key `up` was given, to every command that reaches the server over SSH.
      key = opts[:ssh_key]

      assert_received {:ehosctl,
                       ["server", "tunnel", "--installation", "check", "--ssh-key", ^key]}

      assert_received {:ehosctl,
                       ["server", "status", "--installation", "check", "--ssh-key", ^key]}

      assert_received {:ehosctl, ["install", "--installation", "check", "--version", "0.5.0"]}
      refute_received {:ehosctl, ["upgrade" | _]}

      # The firewall, from this machine: what must answer, then what must not, node ports too.
      firewall = Enum.find(steps, &(&1.id == "firewall"))

      assert firewall.detail ==
               "SSH, HTTP and HTTPS answer; the API server, the kubelet and 2 node ports do not"

      assert Process.get(:probed) == [22, 80, 443, 6443, 10_250, 30_080, 30_443]
      assert Enum.uniq(Process.get(:probed_addresses)) == [{203, 0, 113, 7}]

      g23 = Enum.find(steps, &(&1.id == "g23"))
      assert g23.detail =~ "pod 1 reached it until 2 ms, refused from 55 ms"
      assert g23.detail =~ "pod 3"

      restart = Enum.find(steps, &(&1.id == "restart"))
      assert restart.detail =~ "a fresh credential recorded an entry"
      assert Process.get(:boot) == "boot-2"

      # Every kubectl call names the installation's kubeconfig and context.
      for {"kubectl", args} <- Process.get(:calls) do
        assert ["--kubeconfig", kubeconfig, "--context", "ehos-check" | _rest] = args
        assert kubeconfig == Path.join(dir, "kubeconfig")
      end
    end

    test "deploys ledger by the console's script, in the governance pod, by digest", %{opts: opts} do
      assert {:ok, _steps} = ServerCheck.run(opts)

      [code | _again] =
        for {"kubectl", args} <- Process.get(:calls),
            ["-n", "ehos-system", "exec", "deployment/ehos-governance" | rest] <- [strip(args)],
            do: List.last(rest)

      assert code =~ ~s(image = "#{ServerCheck.ledger_image()}")
      assert code =~ "manifest = "
      assert code =~ "administrator = fn"
      assert code =~ "served_by_shared = fn"
      assert code =~ "Deployments.deploy(admin, environment, image, manifest, opts)"
    end

    test "takes the governance plane down, checks the console refuses and ledger decides, and puts it back",
         %{opts: opts} do
      assert {:ok, _steps} = ServerCheck.run(opts)

      scales =
        for {"kubectl", args} <- Process.get(:calls),
            ["scale", replicas | _governance] <- [strip(args)],
            do: replicas

      assert scales == ["--replicas=0", "--replicas=1"]

      assert {:post, "/api/v1/deployments?environment=production", :down} in Process.get(:console)
      assert {"Bearer clerk-1", 200, :down} in Process.get(:ledger)
      assert {"Bearer auditor-1", 403, :down} in Process.get(:ledger)
    end

    test "puts the governance plane back when ledger fails while it is down", %{opts: opts} do
      Process.put(:ledger_down, 500)

      assert {:error, steps} = ServerCheck.run(opts)
      down = Enum.find(steps, &(&1.id == "governance_down"))
      assert down.outcome == :failed
      assert down.detail =~ "With EHOS down, ledger answered the clerk with 500"
      assert Process.get(:governance) == :up

      assert Enum.map(Enum.drop_while(steps, &(&1.id != "g23")), & &1.outcome) == [
               :not_run,
               :not_run
             ]
    end

    test "stops at the first step that fails, and reports the rest as not run", %{opts: opts} do
      opts = answering(opts, ["install"], fn _args -> {:error, "`helm` failed"} end)

      assert {:error, steps} = ServerCheck.run(opts)

      assert Enum.map(steps, & &1.outcome) ==
               [:passed, :passed, :passed, :passed, :failed] ++ List.duplicate(:not_run, 6)

      assert Enum.at(steps, 4).detail == "`helm` failed"
      assert Enum.at(steps, 5).ms == nil
    end

    test "shows a failed console script without its credentials or sign-in links", %{opts: opts} do
      mock_console_script_failing(
        "invited: /people/log-in/SFMyNTY.secret\ntoken eyJhbGc.eyJzdWI.c2ln\n** (RuntimeError)"
      )

      assert {:error, steps} = ServerCheck.run(opts)
      deploy = Enum.find(steps, &(&1.id == "deploy"))
      assert deploy.detail =~ "first_deployment.exs failed (exit status 1)"
      assert deploy.detail =~ "/people/log-in/[token]"
      assert deploy.detail =~ "token [credential]"
      refute deploy.detail =~ "eyJ"
      refute deploy.detail =~ "SFMyNTY"
    end

    test "retries ledger while Traefik has no route to it yet", %{opts: opts} do
      Process.put(:not_routed, 2)

      assert {:ok, _steps} = ServerCheck.run(opts)
      assert Process.get(:not_routed) == 0
    end

    test "fails G-23 when the environment's rules never refuse the probe's target", %{opts: opts} do
      Process.put(:probe_log, "1 reached\n52 reached\n")

      assert {:error, steps} = ServerCheck.run(opts)
      g23 = Enum.find(steps, &(&1.id == "g23"))
      assert g23.detail =~ "network rules did not hold"
    end
  end

  describe "run/1, when something goes wrong," do
    test "names the kubectl call that failed, and still puts the governance plane back",
         %{opts: opts} do
      for {prefix, answer, step, says} <- [
            {["-n", "ehos-env-production", "logs"], {"error: gone", 1}, "g23",
             "The probe's log could not be read (exit status 1)"},
            {["get", "-o", "jsonpath={.spec.replicas}"], {"error: forbidden", 1},
             "governance_down", "`kubectl` failed with exit status 1"},
            {["scale", "--replicas=1"], {"error: timeout", 1}, "governance_down",
             "EHOS did not come back"},
            {["-n", "ehos-system", "get", "deployment", "ehos-operator"], {"", 0}, "g23",
             "printed nothing"},
            {@pod_address, {:error, :not_found}, "g23", "`kubectl` is not installed"},
            {["-n", "ehos-env-production", "logs"], {"", 0}, "g23",
             "The probe printed no attempt"},
            {["-n", "ehos-system", "exec"], {"Warning: nothing\n", 0}, "deploy",
             "first_deployment.exs printed no FIRST_DEPLOYMENT line"},
            {["-n", "ehos-system", "exec"], {"FIRST_DEPLOYMENT {}\n", 0}, "deploy",
             "printed no clerk's and auditor's tokens"},
            {["-n", "ehos-system", "exec"], {:error, :not_found}, "deploy",
             "`kubectl` is not installed"}
          ] do
        Process.put(:governance, :up)
        Process.put(:kubectl_answers, [{prefix, answer}])

        assert {:error, steps} = ServerCheck.run(opts)
        failed = Enum.find(steps, &(&1.outcome == :failed))
        assert failed.id == step and failed.detail =~ says, inspect({prefix, failed})

        # Scaled back up after every failure but the scaling back itself.
        if prefix != ["scale", "--replicas=1"], do: assert(Process.get(:governance) == :up)
      end
    end

    test "retries ledger while it refuses connections, and stops at any other transport error",
         %{opts: opts} do
      refused = {:error, %Req.TransportError{reason: :econnrefused}}
      Process.put(:ledger_errors, [refused, refused])
      assert {:ok, _steps} = ServerCheck.run(opts)

      Process.put(:ledger_errors, [{:error, %Req.TransportError{reason: :timeout}}])
      assert {:error, steps} = ServerCheck.run(opts)
      serving = Enum.find(steps, &(&1.id == "serving"))
      assert serving.detail == "ledger did not record the clerk's entry: timeout"
    end

    test "retries thirty TLS alerts in a row while ledger's certificate is loaded, no more",
         %{opts: opts} do
      alert = {:error, %Req.TransportError{reason: {:tls_alert, {:unknown_ca, ~c"unknown ca"}}}}
      not_routed = {:ok, %{status: 404, body: "404 page not found\n"}}
      alerts = List.duplicate(alert, 20)
      Process.put(:ledger_errors, alerts ++ [not_routed | alerts])
      assert {:ok, _steps} = ServerCheck.run(opts)

      # A CA that does not match fails within half a minute, not after a minute of retries.
      Process.put(:ledger_errors, List.duplicate(alert, 40))
      assert {:error, steps} = ServerCheck.run(opts)
      assert length(Process.get(:ledger_errors)) == 10
      serving = Enum.find(steps, &(&1.id == "serving"))
      assert serving.detail =~ "ledger did not record the clerk's entry: unknown ca"
    end

    test "fails the restart at once when the reboot does not start", %{opts: opts} do
      remote = fn opts, command ->
        if command =~ "reboot",
          do: {:ok, {"sudo: a terminal is required", 1}},
          else: remote(opts, command)
      end

      assert {:error, steps} = ServerCheck.run(Keyword.put(opts, :remote, remote))
      restart = Enum.find(steps, &(&1.id == "restart"))
      assert restart.detail =~ "`sudo systemctl reboot` failed with exit status 1"
    end

    test "takes SSH's 255 for the reboot unless SSH says the connection never opened",
         %{opts: opts} do
      for {said, outcome} <- [
            {"Connection to 203.0.113.7 closed by remote host.", :passed},
            {"client_loop: send disconnect: Broken pipe", :passed},
            {"Read from remote host 203.0.113.7: Connection reset by peer", :passed},
            {"Timeout, server 203.0.113.7 not responding.", :passed},
            # Keepalives unanswered, which `LogLevel=ERROR` does not print.
            {"", :passed},
            {"kex_exchange_identification: Connection closed by remote host", :failed},
            {"Received disconnect from 203.0.113.7 port 22:2: Too many authentication failures",
             :failed},
            {"Connection timed out during banner exchange", :failed},
            {"kex_exchange_identification: read: Connection reset by peer", :failed},
            {"ssh: connect to host 203.0.113.7 port 22: Connection timed out", :failed},
            {"Permission denied (publickey).", :failed}
          ] do
        Process.put(:boot, "boot-1")

        remote = fn opts, command ->
          if command =~ "reboot" and outcome == :failed,
            do: {:ok, {said, 255}},
            else: remote(opts, command, said)
        end

        {_outcome, steps} = ServerCheck.run(Keyword.put(opts, :remote, remote))
        restart = Enum.find(steps, &(&1.id == "restart"))
        assert restart.outcome == outcome, said

        if outcome == :failed,
          do: assert(restart.detail =~ "`sudo systemctl reboot` failed with exit status 255")
      end
    end

    test "says how long a wait lasted when the run's budget cut it short", %{opts: opts} do
      # The reboot ends about 45 minutes into a run of 35: the wait for the server to come back
      # may last until 15 minutes past the budget, 50 minutes in, not 10 minutes more. Each of the
      # ten steps up to it took a second, two more than before `doctor` and `status`, which the
      # times below take back.
      for {after_reboot, says} <- [
            {45 * 60_000 - 2_000,
             "The server did not come back within 5 minutes: the run's budget left no more " <>
               "of the 10 minutes it waits"},
            {45 * 60_000 + 28_000,
             "The server did not come back within 4 min 30 s: the run's budget left no more " <>
               "of the 10 minutes it waits"},
            {55 * 60_000,
             "The server did not come back: the run's budget left no time to wait for it"}
          ] do
        Process.put(:now, 0)
        Process.put(:boot, "boot-1")

        remote = fn opts, command ->
          if command =~ "reboot" do
            advance(after_reboot)
            {:ok, {"", 0}}
          else
            remote(opts, command)
          end
        end

        assert {:error, steps} = ServerCheck.run(Keyword.put(opts, :remote, remote))
        assert Enum.find(steps, &(&1.id == "restart")).detail == says
      end
    end

    test "reports a step that raises as failed, with the summary still written", %{opts: opts} do
      # The message of a KeyError or MatchError may hold the step's options: it is not shown.
      install = fn args -> raise KeyError, key: :nothing, term: args ++ ["ghcr-token"] end

      assert {:error, steps} = ServerCheck.run(answering(opts, ["install"], install))
      assert Enum.at(steps, 4).detail == "The step raised KeyError"
      refute ServerCheck.summary(steps) =~ "ghcr-token"

      tunnel = fn _args -> exit(:noproc) end
      assert {:error, steps} = ServerCheck.run(answering(opts, ["server", "tunnel"], tunnel))
      assert Enum.at(steps, 2).detail == "The step ended with exit"

      install = fn _args -> :ok end
      assert {:error, steps} = ServerCheck.run(answering(opts, ["install"], install))
      assert Enum.at(steps, 4).detail == "The step returned neither a result nor an error"
    end

    test "gives :mask the bytes the cluster holds as its pull credential, and the auth in them",
         %{opts: opts} do
      test_pid = self()
      auth = Base.encode64("u:t")
      held = Base.encode64(~s({"auths":{"ghcr.io":{"auth":"#{auth}","username":"u"}}}))
      secret = Jason.encode!(%{"data" => %{".dockerconfigjson" => held}}, pretty: true)

      # kubectl merges its warnings, before and after the object, into what the runner reads.
      Process.put(:kubectl_answers, [
        {["-n", "ehos-system", "get", "secret", "ehos-pull-credential", "-o", "json"],
         {"E1216 memcache.go:265] couldn't get resource list\n" <> secret <> "\nWarning: x\n", 0}}
      ])

      mask = fn value ->
        send(test_pid, {:mask, value})
        :ok
      end

      assert {:ok, _steps} = ServerCheck.run(Keyword.put(opts, :mask, mask))
      assert_received {:mask, ^held}
      assert_received {:mask, ^auth}
      refute_received {:mask, _more}
    end

    test "fails the install when the pull credential cannot be read for :mask, printing none of it",
         %{opts: opts} do
      mask = fn _value -> flunk("nothing to mask") end
      hidden = "what it printed is not shown, since it can hold the credential"

      for {answer, detail} <- [
            {{"held-bytes", 1},
             "`kubectl get secret ehos-pull-credential` failed with exit status 1; " <> hidden},
            {{~s({"data":{}}), 0},
             "ehos-system holds no .dockerconfigjson in ehos-pull-credential for the log to mask"},
            {{"held-bytes", 0},
             "`kubectl get secret ehos-pull-credential` printed no JSON object; " <> hidden},
            {{:error, :not_found},
             "`kubectl` is not installed. Run `mix ehos.doctor` to see what is missing"}
          ] do
        Process.put(:kubectl_answers, [
          {["-n", "ehos-system", "get", "secret", "ehos-pull-credential"], answer}
        ])

        assert {:error, steps} = ServerCheck.run(Keyword.put(opts, :mask, mask))
        assert Enum.at(steps, 4).detail == detail
      end
    end

    test "reads no Secret without :mask", %{opts: opts} do
      assert {:ok, _steps} = ServerCheck.run(opts)

      refute Enum.any?(Process.get(:calls), fn {"kubectl", args} -> "secret" in args end)
    end

    test "writes into the probe only the address it parsed, never a scope beside it", %{
      opts: opts
    } do
      Process.put(:kubectl_answers, [
        {@pod_address, {"fe80::1%x' $(id) ;", 0}}
      ])

      assert {:ok, _steps} = ServerCheck.run(opts)

      assert [manifest | _more] = Process.get(:probes)
      assert manifest =~ "/dev/tcp/fe80::1/8000"
      refute manifest =~ "$(id)"
    end

    test "waits for the pods the governance Deployment selects to go, by its own selector",
         %{opts: opts} do
      Process.put(:terminating, 2)

      assert {:ok, _steps} = ServerCheck.run(opts)
      assert Process.get(:terminating) == 0
    end

    test "fails, and puts the governance plane back, while pods its Deployment selects remain",
         %{opts: opts} do
      # As if the chart's labels had changed: only the Deployment's own selector finds the pod.
      Process.put(:kubectl_answers, [
        {["-n", "ehos-system", "get", "pod", "-l", @selector, "-o", "name"],
         {"pod/ehos-governance-7d9f-x2k\n", 0}}
      ])

      assert {:error, steps} = ServerCheck.run(opts)
      down = Enum.find(steps, &(&1.id == "governance_down"))
      assert down.detail == "The governance pods did not go within 2 minutes"
      assert Process.get(:governance) == :up
    end

    test "does not take a listing that fails for the governance pods gone", %{opts: opts} do
      Process.put(:kubectl_answers, [
        {["-n", "ehos-system", "get", "pod", "-l", @selector, "-o", "name"],
         {"error: the server has asked for the client to provide credentials", 1}}
      ])

      assert {:error, steps} = ServerCheck.run(opts)
      assert Enum.find(steps, &(&1.id == "governance_down")).detail =~ "did not go"
    end

    test "refuses a governance selector it cannot read, before scaling anything", %{opts: opts} do
      for {printed, says} <- [
            {"", "printed nothing"},
            {"{}", "selector is not one"},
            {~s({"matchExpressions":[{"key":"tier","operator":"Gt"}]}), "selector is not one"}
          ] do
        Process.put(:calls, [])

        Process.put(:kubectl_answers, [{["get", "-o", "jsonpath={.spec.selector}"], {printed, 0}}])

        assert {:error, steps} = ServerCheck.run(opts)
        assert Enum.find(steps, &(&1.id == "governance_down")).detail =~ says
        refute Enum.any?(Process.get(:calls), fn {_kubectl, args} -> "scale" in args end)
      end
    end

    test "finds the governance pods by the Deployment's whole selector, read once",
         %{opts: opts} do
      Process.put(:kubectl_answers, [
        {["get", "-o", "jsonpath={.spec.selector}"],
         {~s({"matchLabels":{"app":"ehos"},"matchExpressions":[) <>
            ~s({"key":"tier","operator":"In","values":["a","b"]},) <>
            ~s({"key":"canary","operator":"DoesNotExist"},) <>
            ~s({"key":"zone","operator":"NotIn","values":["x"]},) <>
            ~s({"key":"role","operator":"Exists"}]}), 0}}
      ])

      {_outcome, _steps} = ServerCheck.run(opts)
      calls = for {"kubectl", args} <- Process.get(:calls), do: strip(args)
      selector = "app=ehos,tier in (a,b),!canary,zone notin (x),role"

      assert ["-n", "ehos-system", "get", "pod", "-l", selector, "-o", "name"] in calls
      assert Enum.count(calls, &match?(["get", "-o", "jsonpath={.spec.selector}" | _], &1)) == 1
    end

    test "bounds every kubectl call by a request timeout, but those that last as long as their work",
         %{opts: opts} do
      assert {:ok, _steps} = ServerCheck.run(opts)

      for {"kubectl", ["--kubeconfig", _kubeconfig, "--context", _context | args]} <-
            Process.get(:calls) do
        if "exec" in args or "rollout" in args,
          do: refute("--request-timeout=30s" in args, inspect(args)),
          else: assert(["--request-timeout=30s" | _rest] = args)
      end
    end

    test "does not count Traefik's 404 after the restart as the console answering", %{opts: opts} do
      http = fn request ->
        headers = Map.new(request[:headers])

        if headers["host"] == @host and Process.get(:boot) == "boot-2" and
             Process.get(:traefik_404, 2) > 0 do
          Process.put(:traefik_404, Process.get(:traefik_404, 2) - 1)
          {:ok, %{status: 404, body: "404 page not found\n"}}
        else
          http(request)
        end
      end

      assert {:ok, _steps} = ServerCheck.run(Keyword.put(opts, :http, http))
      assert Process.get(:traefik_404) == 0
    end

    test "after the restart, sends its requests to the address the tunnel reads again",
         %{opts: opts, dir: dir} do
      fake = opts[:ehosctl]

      moved =
        answering(opts, ["server", "tunnel"], fn args ->
          result = fake.(args)

          if Process.get(:boot) == "boot-2",
            do: File.write!(Path.join(dir, "tunnel.json"), ~s({"address":"203.0.113.8"}))

          result
        end)

      http = fn request ->
        host = URI.parse(request[:url]).host
        Process.put(:hosts, [host | Process.get(:hosts, [])])
        http(Keyword.put(request, :url, String.replace(request[:url], host, @address)))
      end

      assert {:ok, _steps} = ServerCheck.run(Keyword.put(moved, :http, http))
      assert hd(Process.get(:hosts)) == "203.0.113.8"
    end

    test "starts no step past its budget", %{opts: opts} do
      progress = fn _step -> advance(60_000) end

      assert {:error, steps} = ServerCheck.run(Keyword.merge(opts, progress: progress, budget: 4))
      {passed, [failed | not_run]} = Enum.split_while(steps, &(&1.outcome == :passed))
      assert length(passed) == 4 and failed.outcome == :failed and failed.ms == nil
      assert failed.detail == "Not started: the run's budget is spent"
      assert Enum.all?(not_run, &(&1.outcome == :not_run))
    end

    test "refuses an ingress controller pod address that is not one, before any probe", %{
      opts: opts
    } do
      Process.put(:kubectl_answers, [
        {@pod_address, {"10.0.0.1'; rm -rf /", 0}}
      ])

      assert {:error, steps} = ServerCheck.run(opts)
      assert Enum.find(steps, &(&1.id == "g23")).detail =~ "is not one"
      refute Enum.any?(Process.get(:calls), fn {_kubectl, args} -> "create" in args end)
    end

    test "fails the firewall when a port behind it answers from outside, or SSH does not", %{
      opts: opts
    } do
      Process.put(:open_ports, ["80", "443", "6443", "30443"])

      assert {:error, steps} = ServerCheck.run(opts)

      assert Enum.find(steps, &(&1.id == "firewall")).detail ==
               "From outside, these ports answer and must not: 6443, 30443; " <>
                 "From outside, these ports are not open: 22"

      assert Enum.find(steps, &(&1.id == "deploy")).outcome == :not_run
    end

    test "says when a Service's node port cannot be read", %{opts: opts} do
      Process.put(:kubectl_answers, [{@node_ports, {"30080 http", 0}}])
      assert {:error, steps} = ServerCheck.run(opts)

      assert Enum.find(steps, &(&1.id == "firewall")).detail ==
               ~s(A Service's node port is not a port: "http")
    end

    test "reads no node port when kubectl prints a warning and no Service has one", %{opts: opts} do
      Process.put(:kubectl_answers, [{@node_ports, {"Warning: a notice\n", 0}}])
      assert {:ok, steps} = ServerCheck.run(opts)

      assert Enum.find(steps, &(&1.id == "firewall")).detail ==
               "SSH, HTTP and HTTPS answer; the API server, the kubelet and 0 node ports do not"
    end

    test "says when the tunnel's record names an address that is not one, before SSH or a probe",
         %{opts: opts} do
      Process.put(:tunnel_address, "203.0.113.7 -oProxyCommand=x")
      assert {:error, steps} = ServerCheck.run(opts)

      assert Enum.find(steps, &(&1.id == "tunnel")).detail ==
               ~s(The tunnel's record names no address: "203.0.113.7 -oProxyCommand=x")

      assert Process.get(:probed) == nil
      assert Process.get(:remote_addresses) == nil
    end

    test "gives SSH, the requests and the probes the address it parsed, an IPv6 one in brackets",
         %{opts: opts} do
      Process.put(:tunnel_address, "2001:DB8::7")

      http = fn request ->
        Process.put(:urls, [request[:url] | Process.get(:urls, [])])
        http(Keyword.update!(request, :url, &String.replace(&1, "[2001:db8::7]", @address)))
      end

      assert {:ok, _steps} = ServerCheck.run(Keyword.put(opts, :http, http))
      assert Enum.all?(Process.get(:urls), &String.starts_with?(&1, "https://[2001:db8::7]/"))
      assert Enum.uniq(Process.get(:remote_addresses)) == ["2001:db8::7"]
      assert Enum.uniq(Process.get(:probed_addresses)) == [{8193, 3512, 0, 0, 0, 0, 0, 7}]
    end

    test "fails the firewall when a port that must be closed is refused, which the firewall let in",
         %{opts: opts} do
      Process.put(:open_ports, ["80", "443"])
      Process.put(:refused_ports, ["22", "30080"])

      assert {:error, steps} = ServerCheck.run(opts)

      assert Enum.find(steps, &(&1.id == "firewall")).detail ==
               "From outside, these ports answer and must not: 30080 (refused); " <>
                 "From outside, these ports are not open: 22 (refused)"
    end

    test "says when the tunnel's record names no address", %{opts: opts} do
      assert {:error, steps} =
               ServerCheck.run(answering(opts, ["server", "tunnel"], fn _args -> {:ok, ""} end))

      assert Enum.find(steps, &(&1.id == "tunnel")).detail =~
               "tunnel.json does not say the address"
    end

    test "says when the server's boot cannot be read before the restart", %{opts: opts} do
      remote = fn _opts, _command -> {:ok, {"Permission denied (publickey)", 255}} end

      assert {:error, steps} = ServerCheck.run(Keyword.put(opts, :remote, remote))
      restart = Enum.find(steps, &(&1.id == "restart"))
      assert restart.detail =~ "ssh failed with exit status 255"
    end

    test "says when ledger does not record an entry after the restart", %{opts: opts} do
      remote = fn opts, command ->
        if command =~ "reboot", do: Process.put(:clerk_status, 500)
        remote(opts, command)
      end

      assert {:error, steps} = ServerCheck.run(Keyword.put(opts, :remote, remote))
      restart = Enum.find(steps, &(&1.id == "restart"))
      assert restart.detail =~ "After the restart, ledger did not record an entry: 500"
    end
  end

  describe "summary/1" do
    test "times each step and compares the time from nothing with Stage 10's", %{opts: opts} do
      # A minute as each step starts, and none while it runs: no wait of these steps sleeps.
      progress = fn _step -> advance(60_000) end
      {:ok, steps} = ServerCheck.run(Keyword.put(opts, :progress, progress))

      summary = ServerCheck.summary(steps, version: "0.5.0", provider: "oci")

      assert summary =~
               "EHOS `0.5.0` on `oci`, with `ehosctl` #{Ehosctl.version()} and " <>
                 "`#{ServerCheck.ledger_image()}`"

      assert summary =~ "| Server made from nothing (`ehosctl server up`) | passed | 1 min 0 s |"

      upgraded =
        ServerCheck.summary(steps, version: "0.5.0", upgrade_to: "0.6.0", provider: "oci")

      assert upgraded =~ "EHOS `0.5.0`, upgraded to `0.6.0`, on `oci`"
      assert summary =~ "**From nothing to the application serving: 5.0 min**, against 23.4 min"
    end

    test "says when the application never served", %{opts: opts} do
      opts =
        answering(opts, ["server", "up"], fn _args ->
          {:error, "Out of host capacity | try again"}
        end)

      {:error, steps} = ServerCheck.run(opts)

      summary = ServerCheck.summary(steps)
      assert summary =~ "| **failed** |"
      assert summary =~ "Out of host capacity \\| try again"
      assert summary =~ "| not run | — |"
      assert summary =~ "The application never served"
    end
  end

  describe "down/1" do
    test "removes the server a run made with ehosctl, without asking, then its folder", %{
      opts: opts,
      dir: dir
    } do
      made(dir)
      File.write!(Path.join(dir, "ssh_from.json"), ~s({"entries": []}))

      assert ServerCheck.down(opts) == {:ok, removed(dir)}
      refute File.exists?(dir)

      # With the release that made the server, whose modules remove it when `up` was cut off
      # before it kept them.
      assert_received {:ehosctl,
                       [
                         "server",
                         "down",
                         "--installation",
                         "check",
                         "--yes",
                         "--version",
                         "0.5.0"
                       ]}

      made(dir)
      assert ServerCheck.down(Keyword.put(opts, :version, "newest")) == {:ok, removed(dir)}
      assert_received {:ehosctl, ["server", "down", "--installation", "check", "--yes"]}

      # Modules kept: ehosctl removes the server with them, and would refuse another version, as
      # for a server an earlier check made from another release.
      made(dir)
      File.mkdir_p!(Path.join(dir, "release"))
      File.write!(Path.join([dir, "release", "release.json"]), ~s({"version":"0.4.0"}))
      assert ServerCheck.down(opts) == {:ok, removed(dir)}
      assert_received {:ehosctl, ["server", "down", "--installation", "check", "--yes"]}
    end

    test "keeps the folder when ehosctl does not remove the server", %{opts: opts, dir: dir} do
      made(dir)

      opts =
        answering(opts, ["server", "down"], fn _args -> {:error, "The provider refused"} end)

      assert ServerCheck.down(opts) == {:error, "The provider refused"}
      assert File.exists?(Path.join(dir, "server.tfvars.json"))
    end

    # The stacktrace of a program that cannot start holds its environment, the secrets included.
    test "tells only the kind of an error that stops ehosctl from starting", %{
      opts: opts,
      dir: dir
    } do
      made(dir)
      mock_environment(%{"EHOS_STATE_PASSPHRASE" => "p", "GHCR_TOKEN" => "t"})
      expect(CommandRunnerMock, :run_env, fn _binary, _args, _env -> :erlang.error(:eacces) end)

      opts =
        opts
        |> Keyword.delete(:ehosctl)
        |> Keyword.merge(binary: "/bin/ehosctl", env: &EnvironmentMock.get/1)

      assert ServerCheck.down(opts) ==
               {:error, "/bin/ehosctl could not be started: ErlangError"}

      assert File.exists?(Path.join(dir, "server.tfvars.json"))
    end

    test "says the server is removed when its folder cannot be", %{opts: opts, dir: dir} do
      made(dir)
      locked = Path.join(dir, "locked")
      File.mkdir_p!(locked)
      File.write!(Path.join(locked, "file"), "")
      File.chmod!(locked, 0o500)
      on_exit(fn -> File.chmod(locked, 0o700) end)

      # Which path File.rm_rf/1 names, and why, differs between Linux and macOS.
      assert {:error, "The server is removed, but the check could not remove " <> rest} =
               ServerCheck.down(opts)

      assert String.ends_with?(rest, "). Remove the folder #{dir} before the next run.")
      assert File.exists?(Path.join(locked, "file"))
    end

    test "succeeds without removing anything when no server was made", %{opts: opts, dir: dir} do
      File.mkdir_p!(dir)

      assert ServerCheck.down(opts) ==
               {:ok, "No server ehos-check was made, so nothing is removed"}

      assert File.exists?(dir)
      refute_received {:ehosctl, _args}
    end

    test "refuses a name that cannot be an installation's before looking for its files", %{
      opts: opts,
      tmp_dir: tmp_dir
    } do
      # A server.tfvars.json outside the installations, which `../x` would reach.
      File.mkdir_p!(Path.join(tmp_dir, "x"))
      File.write!(Path.join([tmp_dir, "x", "server.tfvars.json"]), "{}")

      assert {:error, message} = ServerCheck.down(Keyword.put(opts, :name, "../x"))
      assert message =~ "2 to 16 lowercase letters"
      refute_received {:ehosctl, _args}
    end
  end

  describe "run/1 with an upgrade" do
    test "upgrades to the later release, finds ledger serving with its credentials, and is refused the way back",
         %{opts: opts} do
      assert {:ok, steps} = ServerCheck.run(Keyword.put(opts, :upgrade_to, "0.6.0"))

      assert Enum.map(Enum.take(steps, -3), &{&1.id, &1.outcome}) == [
               {"upgrade", :passed},
               {"upgraded", :passed},
               {"downgrade", :passed}
             ]

      assert_received {:ehosctl, ["upgrade", "--installation", "check", "--to", "0.6.0", "--yes"]}

      assert_received {:ehosctl, ["upgrade", "--installation", "check", "--to", "0.5.0", "--yes"]}
      downgrade = List.last(steps)
      assert downgrade.detail =~ "Refused: ehosctl: check runs EHOS 0.6.0, and 0.5.0 is older"

      # The clerk's credential from the first deploy, after the restart's, still verifies.
      assert List.last(Process.get(:ledger)) == {"Bearer clerk-2", 200, :up}
    end

    test "fails when the cluster says another version runs after the upgrade", %{opts: opts} do
      Process.put(:upgrade_records, "0.5.0")
      assert {:error, steps} = ServerCheck.run(Keyword.put(opts, :upgrade_to, "0.6.0"))
      upgrade = Enum.find(steps, &(&1.id == "upgrade"))
      assert upgrade.outcome == :failed
      assert upgrade.detail =~ "the cluster says EHOS 0.5.0 runs, not 0.6.0"
    end

    # ehos_platform 0.30.0: `Install.installed/1` reads each revision after the deployed one,
    # and fails when it cannot; what runs is read without them.
    test "reads the version that runs past a later failed revision it cannot read", %{opts: opts} do
      Process.put(
        :helm_history,
        {~s([{"revision":1,"status":"superseded"},{"revision":2,"status":"deployed"},) <>
           ~s({"revision":3,"status":"failed"}]), 0}
      )

      Process.put(:unreadable_revision, "3")
      assert {:ok, steps} = ServerCheck.run(Keyword.put(opts, :upgrade_to, "0.6.0"))
      upgrade = Enum.find(steps, &(&1.id == "upgrade"))
      assert {upgrade.outcome, upgrade.detail} == {:passed, "EHOS 0.5.0 upgraded to 0.6.0"}
    end

    test "fails with what helm printed when the release cannot be read after the upgrade", %{
      opts: opts
    } do
      Process.put(:helm_history, {"Error: Kubernetes cluster unreachable\n", 1})
      assert {:error, steps} = ServerCheck.run(Keyword.put(opts, :upgrade_to, "0.6.0"))
      upgrade = Enum.find(steps, &(&1.id == "upgrade"))

      assert {upgrade.outcome, upgrade.detail} ==
               {:failed,
                "`helm` failed with exit status 1.\nIs the tunnel open? `ehosctl server tunnel` " <>
                  "opens it.\nError: Kubernetes cluster unreachable\n"}
    end

    test "fails when the downgrade is not refused", %{opts: opts} do
      Process.put(:downgrade_allowed, true)
      assert {:error, steps} = ServerCheck.run(Keyword.put(opts, :upgrade_to, "0.6.0"))
      assert List.last(steps).detail =~ "`ehosctl upgrade --to 0.5.0` was not refused"
    end
  end

  describe "run/1 running the binary" do
    test "refuses a name that cannot be an installation's before it makes any directory", %{
      opts: opts,
      tmp_dir: tmp_dir
    } do
      opts =
        opts
        |> Keyword.delete(:ehosctl)
        |> Keyword.merge(binary: "/bin/ehosctl", name: "../x")

      assert {:error, [doctor | _]} = ServerCheck.run(opts)
      assert doctor.detail =~ "2 to 16 lowercase letters"
      refute File.exists?(Path.join(tmp_dir, "x"))
    end

    test "runs ehosctl with its configuration in the installation's directory, and says how it failed",
         %{opts: opts, dir: dir} do
      opts =
        opts
        |> Keyword.delete(:ehosctl)
        |> Keyword.merge(binary: "/bin/ehosctl", env: &EnvironmentMock.get/1)

      mock_environment(%{"EHOS_STATE_PASSPHRASE" => "p", "GHCR_TOKEN" => "t"})

      mock_ehosctl_doctor_reported(
        {"helm: missing\nsee https://e.test/oauth/authorize?state=s\n", 1}
      )

      assert {:error, [doctor | _]} = ServerCheck.run(opts)
      assert doctor.detail =~ "`ehosctl doctor` failed with exit status 1:\nhelm: missing"
      assert doctor.detail =~ "see [address]"
      assert_received {:env, env}
      assert {"EHOSCTL_CONFIG_DIR", Path.join(dir, "ehosctl")} in env
      assert {"EHOSCTL_INSTALLATION", nil} in env
      assert {"EHOSCTL_INSTALL_DIR", "/bin/unpacked"} in env
      # EhosPlatform's runner withholds these two unless they are given.
      assert {"EHOS_STATE_PASSPHRASE", "p"} in env
      assert {"GHCR_TOKEN", "t"} in env
    end

    test "gives ehosctl no passphrase and no token when this process has none", %{opts: opts} do
      opts =
        opts
        |> Keyword.delete(:ehosctl)
        |> Keyword.merge(binary: "/bin/ehosctl", env: &EnvironmentMock.get/1)

      mock_environment(%{})
      mock_ehosctl_doctor_reported({"helm: missing\n", 1})

      assert {:error, [_doctor | _]} = ServerCheck.run(opts)
      assert_received {:env, env}
      refute List.keymember?(env, "EHOS_STATE_PASSPHRASE", 0)
      refute List.keymember?(env, "GHCR_TOKEN", 0)
    end
  end

  # #740: Oracle's key reaches the disk only for what acts on Oracle.
  describe "oracle?/2" do
    test "a run on oci, and a down of an installation recorded on Oracle, before D-83 too", %{
      opts: opts,
      dir: dir
    } do
      assert ServerCheck.oracle?(:run, opts)
      refute ServerCheck.oracle?(:run, Keyword.put(opts, :provider, "aws"))

      # Nothing made, nothing for down to remove.
      refute ServerCheck.oracle?(:down, opts)

      File.mkdir_p!(dir)
      File.write!(Path.join(dir, "installation.json"), ~s({"provider": "gcp"}))
      refute ServerCheck.oracle?(:down, opts)

      File.write!(Path.join(dir, "installation.json"), ~s({"provider": "oci"}))
      assert ServerCheck.oracle?(:down, opts)

      # Made before D-83: Oracle's variables and a state, no installation.json.
      File.rm!(Path.join(dir, "installation.json"))
      File.write!(Path.join(dir, "server.tfvars.json"), ~s({"tenancy_ocid": "t"}))
      File.write!(Path.join(dir, "terraform.tfstate"), "encrypted")
      assert ServerCheck.oracle?(:down, opts)

      # A name no installation can have reads nothing.
      refute ServerCheck.oracle?(:down, Keyword.put(opts, :name, "../check"))
    end
  end

  describe "oci_credentials/1" do
    @oci %{
      "OCI_TENANCY_OCID" => "ocid1.tenancy.oc1..t",
      "OCI_USER_OCID" => "ocid1.user.oc1..u",
      "OCI_FINGERPRINT" => "aa:bb",
      "OCI_REGION" => "eu-frankfurt-1",
      "OCI_PRIVATE_KEY" => "-----BEGIN PRIVATE KEY-----\nkey\n-----END PRIVATE KEY-----"
    }

    test "writes Oracle's configuration and key, readable by their owner alone", %{
      tmp_dir: tmp_dir
    } do
      dir = Path.join(tmp_dir, "oci")

      assert ServerCheck.oci_credentials(oci_dir: dir, env: &@oci[&1]) == :ok

      config = File.read!(Path.join(dir, "config"))
      key_file = Path.join(dir, "ehos-ci-api-key.pem")

      assert {:ok, %{tenancy: "ocid1.tenancy.oc1..t", region: "eu-frankfurt-1"}} =
               Provider.parse_oci_config(config, "DEFAULT")

      assert config =~ "key_file=#{key_file}"
      assert File.read!(key_file) == @oci["OCI_PRIVATE_KEY"] <> "\n"

      for path <- [dir, key_file, Path.join(dir, "config")] do
        assert Bitwise.band(File.stat!(path).mode, 0o077) == 0, path
      end

      # A later step of the same job writes the same, which is kept.
      assert ServerCheck.oci_credentials(oci_dir: dir, env: &@oci[&1]) == :ok
    end

    test "leaves a person's configuration alone", %{tmp_dir: tmp_dir} do
      dir = Path.join(tmp_dir, "oci")
      File.mkdir_p!(dir)
      File.write!(Path.join(dir, "config"), "[DEFAULT]\ntenancy=mine\n")

      assert ServerCheck.oci_credentials(oci_dir: dir, env: fn _name -> nil end) == :ok

      assert ServerCheck.oci_credentials(oci_dir: dir, env: &@oci[&1]) ==
               {:error,
                "#{Path.join(dir, "config")} exists and differs from the one the secrets give; " <>
                  "it was not overwritten"}

      assert File.read!(Path.join(dir, "config")) == "[DEFAULT]\ntenancy=mine\n"
    end

    test "refuses some of the variables without the others", %{tmp_dir: tmp_dir} do
      env = fn name -> if name == "OCI_PRIVATE_KEY", do: "", else: @oci[name] end

      assert {:error, message} = ServerCheck.oci_credentials(oci_dir: tmp_dir, env: env)
      assert message =~ "OCI_PRIVATE_KEY unset"
      refute File.exists?(Path.join(tmp_dir, "config"))
    end
  end

  describe "ssh_key/2" do
    test "makes a key when there is none, and keeps one that exists", %{tmp_dir: tmp_dir} do
      path = Path.join([tmp_dir, "ssh", "ehos_check"])

      mock_ssh_keygen_making(path)

      assert ServerCheck.ssh_key(path, CommandRunnerMock) == {:ok, path}
      assert Bitwise.band(File.stat!(Path.dirname(path)).mode, 0o077) == 0
      assert ServerCheck.ssh_key(path, CommandRunnerMock) == {:ok, path}
    end

    test "says why ssh-keygen made no key", %{tmp_dir: tmp_dir} do
      path = Path.join(tmp_dir, "ehos_check")
      mock_ssh_keygen({"Saving key failed", 1})
      mock_ssh_keygen({:error, :not_found})

      assert ServerCheck.ssh_key(path, CommandRunnerMock) ==
               {:error, "`ssh-keygen` failed with exit status 1:\nSaving key failed"}

      assert ServerCheck.ssh_key(path, CommandRunnerMock) ==
               {:error, "`ssh-keygen` is not installed"}
    end
  end

  # The fake ehosctl of `opts`, with the commands that start with `prefix` answered by `answer`.
  defp answering(opts, prefix, answer) do
    fake = opts[:ehosctl]

    Keyword.put(opts, :ehosctl, fn args ->
      if List.starts_with?(args, prefix), do: answer.(args), else: fake.(args)
    end)
  end

  defp removed(dir),
    do: "removed\nThe check removed the folder #{dir}, so ehosctl's advice about it is done."

  # What `up` records before any apply; an ehos_platform from ehos-tools#345 on needs
  # installation.json.
  defp made(dir) do
    File.mkdir_p!(dir)
    File.write!(Path.join(dir, "server.tfvars.json"), "{}")
    File.write!(Path.join(dir, "installation.json"), ~s({"provider": "oci"}))
  end

  # ehosctl, as it answers on a server, writing what it leaves beside the installation.
  defp ehosctl(dir, ["server", "up" | _]) do
    File.mkdir_p!(dir)
    File.write!(Path.join(dir, "server.tfvars.json"), "{}")
    File.write!(Path.join(dir, "installation.json"), ~s({"provider": "oci"}))
    {:ok, "==> Making the server\nThe server ehos-check is up at #{@address} with k3s."}
  end

  defp ehosctl(dir, ["server", "tunnel" | _]) do
    File.write!(
      Path.join(dir, "tunnel.json"),
      ~s({"address":"#{Process.get(:tunnel_address, @address)}","port":16443})
    )

    File.write!(Path.join(dir, "kubeconfig"), "{}")
    {:ok, "The tunnel is open"}
  end

  defp ehosctl(_dir, ["server", "status" | _]),
    do: {:ok, "ehos-check at #{@address}: 2 CPUs, 12 GB\nk3s: Ready"}

  defp ehosctl(dir, ["install" | _]) do
    File.write!(Path.join(dir, "install.json"), ~s({"host":"#{@host}"}))
    Process.put(:runs, "0.5.0")
    {:ok, "EHOS is running"}
  end

  # Up from what runs, or down, which ehosctl refuses before it asks anything.
  defp ehosctl(_dir, ["upgrade", "--installation", "check", "--to", to, "--yes"]) do
    if Version.compare(to, Process.get(:runs)) == :gt,
      do: upgrade_to(to),
      else: downgrade_to(to)
  end

  defp ehosctl(_dir, ["server", "down" | _]), do: {:ok, "removed"}
  defp ehosctl(_dir, ["doctor"]), do: {:ok, "helm 4.3.0 ok"}

  defp upgrade_to(to) do
    Process.put(:runs, Process.get(:upgrade_records, to))
    {:ok, "check runs EHOS 0.5.0; moving it to #{to}."}
  end

  defp downgrade_to(to) do
    if Process.get(:downgrade_allowed),
      do: {:ok, "moved"},
      else:
        {:error,
         "`ehosctl upgrade --installation check --to #{to} --yes` failed with exit status 2:\n" <>
           "ehosctl: check runs EHOS #{Process.get(:runs)}, and #{to} is older. Nothing was " <>
           "changed."}
  end

  # What the Helm release records, as `EhosPlatform.Install.what_runs/1` reads it.
  defp helm(["history" | _]) do
    Process.get(
      :helm_history,
      {~s([{"revision":1,"status":"superseded"},{"revision":2,"status":"deployed"}]), 0}
    )
  end

  defp helm(["get", "values" | args]) do
    if Process.get(:unreadable_revision) in args,
      do: {"Error: release: not found\n", 1},
      else: values()
  end

  # The objects the revision applied, which say nothing of four eyes here.
  defp helm(["get", "manifest" | _]), do: {"", 0}

  defp values do
    version = Process.get(:runs, "0.5.0")
    {Jason.encode!(%{"installed" => %{"version" => version, "image" => "i", "chart" => "c"}}), 0}
  end

  # A server with EHOS installed, as kubectl sees it.
  defp kubectl(args) do
    Process.put(:calls, (Process.get(:calls) || []) ++ [{"kubectl", args}])
    args = strip(args)

    # A test makes the calls that start with one of these fail, or answer as it says.
    case Enum.find(Process.get(:kubectl_answers, []), &List.starts_with?(args, elem(&1, 0))) do
      {_prefix, answer} -> answer
      nil -> answer(args)
    end
  end

  defp answer(["-n", "ehos-system", "exec" | _rest]) do
    n = (Process.put(:issued, (Process.get(:issued) || 0) + 1) || 0) + 1

    printed = %{
      deployment: %{id: "d"},
      clerk: %{token: "clerk-#{n}"},
      auditor: %{token: "auditor-#{n}"}
    }

    {"Warning: a notice\nFIRST_DEPLOYMENT " <> Jason.encode!(printed) <> "\n", 0}
  end

  defp answer(["get", "-o", "jsonpath={.spec.replicas}" | _governance]), do: {"1", 0}

  defp answer(["get", "-o", "jsonpath={.spec.selector}" | _governance]),
    do: {~s({"matchLabels":#{@labels}}), 0}

  # The governance pod, until it has been scaled down and terminated: a test makes it take
  # `:terminating` more looks to go.
  defp answer(["-n", "ehos-system", "get", "pod", "-l", @selector, "-o", "name"]) do
    terminating = Process.get(:terminating, 0)

    cond do
      Process.get(:governance) == :up ->
        {"pod/ehos-governance-7d9f-x2k\n", 0}

      terminating > 0 ->
        Process.put(:terminating, terminating - 1)
        {"Warning: a notice\npod/ehos-governance-7d9f-x2k\n", 0}

      true ->
        {"Warning: a notice\n", 0}
    end
  end

  defp answer(["-n", "ehos-env-production", "create", "-f", path]) do
    Process.put(:probes, (Process.get(:probes) || []) ++ [File.read!(path)])
    {"pod/created", 0}
  end

  defp answer(["scale", "--replicas=" <> replicas | _governance]) do
    Process.put(:governance, if(replicas == "0", do: :down, else: :up))
    {"scaled", 0}
  end

  defp answer(["get", "pod", "--all-namespaces", _running, "-l", _pods, "-o", "jsonpath=" <> _]),
    do: {"10.42.0.9", 0}

  defp answer(["-n", "ehos-system", "get", "deployment", "ehos-operator" | _rest]),
    do: {@ehos_image, 0}

  defp answer(["-n", "ehos-env-production", "get", "pod", _pod, "-o", "jsonpath={.status" <> _]),
    do: {"Succeeded", 0}

  defp answer(["-n", "ehos-env-production", "logs", _pod]),
    do: {Process.get(:probe_log, "2 reached\n55 refused\n108 refused\n"), 0}

  defp answer(@node_ports), do: {"Warning: a notice\n30080 30443 30080", 0}

  defp answer(_other), do: {"", 0}

  defp strip([
         "--kubeconfig",
         _kubeconfig,
         "--context",
         _context,
         "--request-timeout=30s" | args
       ]),
       do: args

  defp strip(["--kubeconfig", _kubeconfig, "--context", _context | args]), do: args

  defp remote(opts, command) do
    Process.put(:remote_addresses, [opts[:address] | Process.get(:remote_addresses, [])])
    remote(opts, command, "Connection closed by remote host")
  end

  defp remote(_opts, "cat /proc/sys/kernel/random/boot_id", _said),
    do: {:ok, {Process.get(:boot) <> "\n", 0}}

  # The server goes down under SSH, which says so and exits 255.
  defp remote(_opts, "sudo systemctl reboot", said) do
    Process.put(:boot, "boot-2")
    {:ok, {said, 255}}
  end

  defp advance(ms), do: Process.put(:now, Process.get(:now, 0) + ms)

  # EHOS's console and ledger, at the server's address.
  defp http(request) do
    url = URI.parse(request[:url])
    assert url.host == @address
    headers = Map.new(request[:headers])
    assert request[:connect_options][:hostname] == headers["host"]

    if headers["host"] == @host,
      do: console_http(request[:method], url),
      else: ledger_http(headers)
  end

  defp console_http(method, url) do
    governance = Process.get(:governance)
    path = if url.query, do: url.path <> "?" <> url.query, else: url.path
    Process.put(:console, (Process.get(:console) || []) ++ [{method, path, governance}])

    if governance == :down,
      do: {:error, %Req.TransportError{reason: :closed}},
      else: {:ok, %{status: 200, body: ""}}
  end

  defp ledger_http(headers) do
    assert headers["host"] == "ledger.production." <> @host
    not_routed = Process.get(:not_routed, 0)

    case Process.get(:ledger_errors, []) do
      [error | rest] ->
        Process.put(:ledger_errors, rest)
        error

      [] ->
        ledger_answer(headers, not_routed)
    end
  end

  defp ledger_answer(headers, not_routed) do
    if not_routed > 0 do
      Process.put(:not_routed, not_routed - 1)
      {:ok, %{status: 404, body: "404 page not found\n"}}
    else
      auth = headers["authorization"]
      governance = Process.get(:governance)
      status = ledger_status(auth, governance, Process.get(:ledger_down))
      Process.put(:ledger, (Process.get(:ledger) || []) ++ [{auth, status, governance}])
      {:ok, %{status: status, body: %{}}}
    end
  end

  defp ledger_status(_auth, :down, status) when is_integer(status), do: status
  defp ledger_status(nil, _governance, _down), do: 401

  defp ledger_status("Bearer clerk-" <> _n, _governance, _down),
    do: Process.get(:clerk_status, 200)

  defp ledger_status(_auditor, _governance, _down), do: 403

  defp mock_sleep do
    stub(ClockMock, :sleep, fn ms ->
      advance(ms)
      :ok
    end)
  end

  # kubectl and helm, as they answer on a server with EHOS installed. From ehos_platform 0.30.0
  # on, `Install.what_runs/1` reads the release through `run_bounded/3` (ehos-tools#1850).
  defp mock_cluster do
    stub(CommandRunnerMock, :run, fn
      "kubectl", args -> kubectl(args)
      "helm", args -> helm(args)
    end)

    stub(CommandRunnerMock, :run_bounded, fn "helm", args, _timeout -> helm(args) end)
  end

  # The server's firewall, from outside: SSH, HTTP and HTTPS answer unless a test says which do.
  # A port named in :refused_ports refuses, as the server does where the firewall lets it through.
  defp mock_firewall do
    stub(PortProbeMock, :answer, fn address, port, 3_000 ->
      Process.put(:probed, (Process.get(:probed) || []) ++ [port])
      Process.put(:probed_addresses, [address | Process.get(:probed_addresses, [])])

      cond do
        Integer.to_string(port) in Process.get(:open_ports, ["22", "80", "443"]) -> :open
        Integer.to_string(port) in Process.get(:refused_ports, []) -> :refused
        true -> :silent
      end
    end)
  end

  # The cluster, where the console's script fails with `output`.
  defp mock_console_script_failing(output) do
    stub(CommandRunnerMock, :run, fn "kubectl", args -> console_script(args, output) end)
  end

  defp console_script(args, output) do
    case strip(args) do
      ["-n", "ehos-system", "exec" | _rest] -> {output, 1}
      _other -> kubectl(args)
    end
  end

  # What `ehosctl` is given from this process's environment, each name read once.
  defp mock_environment(environment), do: expect(EnvironmentMock, :get, 2, &environment[&1])

  defp mock_ehosctl_doctor_reported(answer) do
    test_pid = self()

    expect(CommandRunnerMock, :run_env, fn "/bin/ehosctl", ["doctor"], env ->
      send(test_pid, {:env, env})
      answer
    end)
  end

  defp mock_ssh_keygen_making(path) do
    expect(CommandRunnerMock, :run, fn "ssh-keygen", args ->
      assert args == ["-t", "ed25519", "-N", "", "-q", "-C", "ehos-server-check", "-f", path]
      File.write!(path, "private")
      {"", 0}
    end)
  end

  defp mock_ssh_keygen(answer),
    do: expect(CommandRunnerMock, :run, fn "ssh-keygen", _args -> answer end)
end
