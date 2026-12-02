defmodule Ehos.Cluster.UtilityServiceTest do
  # D-175 (#1599, #1607), on the local cluster: a utility service, an image with no Elixir
  # (test/apps/converter), is deployed to an ephemeral environment of its own and promoted to
  # production by the paths an application takes; its pod, marked as a utility service's, opens no
  # connection to another pod of its environment, while it still resolves names. An application
  # that asks for it, `converter-caller` (the same image, with an application's manifest), opens a
  # connection to it only while a service agreement holds, and reads its address from its
  # environment then; no other pod of the environment ever does. The service's log lines are read
  # through EHOS's API under its name.
  #
  # (#1619) The converter names one host outside, example.com: it reaches that host through a
  # proxy of its own and no other host outside, and the caller reaches it only once both sides of
  # its service agreement agree.
  #
  # (#1789) D-188's last Confirmation item: a developer signed in to the released `ehosctl` sets,
  # lists, agrees to, withdraws and removes the converter's service entry on a template of its own
  # for `converter-caller`, and EHOS holds what each command said.
  #
  # (#1790) D-188: `converter-caller`'s pull request preview, made from the template
  # `converter-previews`, whose service entry names the converter from `services`, gets a copy of
  # the converter's build there. The caller in the preview reaches the copy at the address it is
  # given; no pod of another namespace, production's included, reaches the copy or is reached by it.
  #
  # Production is `services`, an environment of its own, so that the other tests keep theirs. The
  # service's ephemeral environment counts against the installation's six (D-98) while the module
  # runs, and is removed when it ends; the caller's is removed once the caller is promoted, and its
  # preview, `converter-caller-preview`, is removed when its test ends.
  use Ehos.ClusterCase, async: false

  import Ehos.Ehosctl,
    only: [binary!: 0, json: 1, json!: 2, login!: 3, run: 2, shown: 1, terminal!: 3]

  alias Ehos.Dev.Cluster

  @moduletag timeout: :timer.minutes(20)
  @moduletag evidence: "D-175"
  @moduletag :tmp_dir

  @script "test/support/cluster/utility_service.exs"
  @marker "UTILITY_SERVICE"
  @source "test/apps/converter"
  # The ephemeral environment `candidate_in` (test/support/cluster/environment.exs) deploys to.
  @ephemeral "converter-candidate"
  @caller "converter-caller"
  @caller_ephemeral "converter-caller-candidate"
  @preview "converter-caller-preview"
  @template "converter-previews"
  # The template the released `ehosctl` sets its service entry on, apart from the preview test's.
  @ehosctl_template "converter-ehosctl"
  @variable "EHOS_SERVICE_CONVERTER_URL"
  @production "services"
  @label "ehos.empowered.house/kind"

  setup_all do
    cluster = Cluster.parse_config(File.read!(Cluster.config_file()))

    {:ok, digest} =
      Cluster.build_and_push(cluster, "converter", Ehos.Dev.path(@source), [])

    image = "#{cluster.registry}:#{cluster.registry_port}/converter@#{digest}"

    # A run before this one may have left its service agreement given: a promotion that adds a
    # host would then decide for the caller too, which the service's owner may not.
    _withdrawn = agreement("withdraw")

    on_exit(fn ->
      for ephemeral <- [@ephemeral, @caller_ephemeral, @preview] do
        with %{"refused" => reason} <-
               governance_eval!(@script, @marker, action: "remove", ephemeral: ephemeral) do
          IO.warn("#{ephemeral} was not removed, and the next run uses it again: #{reason}")
        end
      end
    end)

    promoted =
      governance_eval!(@script, @marker,
        action: "promote",
        ehos_yaml: File.read!(Path.join(@source, "ehos.yaml")),
        image: image,
        production: @production
      )

    await_deployment(promoted["production"], "active", 600)

    # The caller after the service: EHOS deploys no application to production before a utility
    # service it asks for runs there.
    calling =
      governance_eval!(@script, @marker,
        action: "caller",
        manifest: caller_manifest(),
        caller_name: @caller,
        image: image,
        production: @production
      )

    await_deployment(calling["production"], "active", 600)

    # A run before this one may have left its service agreement given.
    _withdrawn = agreement("withdraw")

    %{
      promoted: promoted,
      digest: digest,
      image: image,
      namespace: "ehos-env-#{@production}"
    }
  end

  # An application's manifest for the converter's image, which asks to call the converter.
  defp caller_manifest do
    Jason.encode!(%{
      "schema" => "ehos.manifest/v9",
      "ehos_yaml" => "ehos.yaml/v8",
      "application" => @caller,
      "offers" => %{
        "capabilities" => [
          %{
            "name" => "#{@caller}.convert",
            "command" => "convert",
            "label" => "Convert an invoice",
            "process" => "invoicing",
            "principals" => ["human"]
          }
        ],
        "roles" => [
          %{
            "name" => "#{@caller}.clerk",
            "label" => "Clerk",
            "capabilities" => ["#{@caller}.convert"]
          }
        ]
      },
      # Small, as the converter's own Python is: it stays running in `services` after the module,
      # on the Cluster job's one node, whose CPU the other modules need (#919).
      "needs" => %{
        "services" => [%{"name" => "converter"}],
        "compute" => %{"cpu" => "10m", "memory" => "64Mi"}
      },
      "serves" => [%{"name" => "http", "port" => 8080}],
      "health" => %{"port" => 8081, "ready" => "/ready", "live" => "/live"}
    })
  end

  defp agreement(action),
    do:
      governance_eval!(@script, @marker,
        action: action,
        service: "converter",
        caller: @caller,
        production: @production
      )

  test "is deployed as a utility service, and promoted to production from the same digest",
       %{promoted: promoted, digest: digest, namespace: ns} do
    assert promoted["kind"] == "service"
    assert promoted["promotion"]["state"] == "approved"
    assert promoted["candidate"]["image_digest"] == digest
    assert promoted["production"]["image_digest"] == digest

    pod = one_pod!(ns, "converter")
    labels = pod["metadata"]["labels"]

    assert labels[@label] == "service"
    assert labels["ehos.empowered.house/application"] == "converter"

    [status] = pod["status"]["containerStatuses"]
    assert String.ends_with?(status["imageID"], "@" <> digest)
  end

  # D-175's Confirmation: an application with no service agreement cannot open a connection to a
  # utility service, one whose service agreement holds can, and it cannot open a new one once the
  # service agreement is withdrawn. No pod of no application reaches it at any point.
  test "an application reaches it only while its service agreement holds, at the address it is given",
       %{promoted: promoted, namespace: ns, tmp_dir: dir} do
    service = service_ip!(ns)

    await("#{@caller} could still reach the converter with no service agreement", 120, fn ->
      caller_reaches(ns, service) == "blocked"
    end)

    refute probe(ns, service, 8080, dir, %{}, until_blocked: true) =~ "reached"
    assert agreement("agree") == %{"decided" => true}

    # D-175 (#1619): the converter names a host outside, so the service's side alone holds nothing:
    # the operator writes no rule for the caller, which stays refused, until the caller's side
    # agrees. Waited for as long as a rule takes to reach the cluster, so a rule written would show.
    Process.sleep(:timer.seconds(30))
    assert caller_reaches(ns, service) == "blocked"
    refute given_address?(hd(pods(ns, @caller)))
    assert agreement("agree_application") == %{"decided" => true}

    # Random and of one length, so no line of an earlier run holds it, even as a prefix.
    marker = "convert-" <> Base.encode16(:crypto.strong_rand_bytes(8), case: :lower)

    # The pods that start after it is given have the address, and the rule admits them.
    converted =
      await("#{@caller} did not reach the converter at its address", 300, fn ->
        case convert_from_caller(ns, marker) do
          {:ok, output} -> output
          :error -> nil
        end
      end)

    assert converted =~ "http://converter-http.#{ns}.svc:8080"
    assert converted =~ String.upcase(marker)

    # A pod of no application is still refused while the service agreement holds.
    refute probe(ns, service, 8080, dir, %{}, until_blocked: true) =~ "reached"

    logs = "/api/v1/applications/converter/environments/#{@production}/logs"

    await("the converter's lines could not be read through EHOS", 180, fn ->
      # This run's line alone: the environment keeps the lines of earlier runs.
      case request(logs <> "?since=1h&grep=#{marker}",
             headers: [{"authorization", "Bearer #{promoted["token"]}"}]
           ) do
        {:ok, %{status: 200, body: %{"lines" => [_ | _] = lines}}} ->
          Enum.all?(lines, &(&1["fields"]["ehos.application"] == "converter"))

        _other ->
          false
      end
    end)

    assert agreement("withdraw") == %{"decided" => true}

    await("#{@caller} could still open a connection after the withdrawal", 120, fn ->
      caller_reaches(ns, service) == "blocked"
    end)
  end

  # D-175's Confirmation (#1619): the converter's own pod reaches the host it names through its
  # proxy, and no other host outside, through the proxy or directly.
  test "it reaches a host it names, and no other host outside the installation",
       %{namespace: ns} do
    pod = one_pod!(ns, "converter")

    {output, 0} =
      exec_python(ns, pod, """
      import os, socket, ssl, urllib.error, urllib.request
      assert os.environ.get("HTTPS_PROXY") or os.environ.get("https_proxy")
      # The proxy decides by the name in the handshake; whether the image trusts the host's
      # certificate is not what is tried here.
      context = ssl._create_unverified_context()
      for url in ["https://example.com/", "https://www.iana.org/"]:
          try:
              urllib.request.urlopen(url, timeout=10, context=context).read(1)
              print("reached", url)
          # The proxy refuses a tunnel it does not admit with an error page of its own, over TLS
          # with its own certificate: an answer that carries its error is its refusal. Any other
          # HTTP answer, an error status included, came from the host.
          except urllib.error.HTTPError as answer:
              if answer.headers.get("X-Squid-Error"):
                  print("refused", url, answer.headers.get("X-Squid-Error"))
              else:
                  print("reached", url)
          # Anything else, a name that did not resolve included, is printed as it is; only the
          # proxy's own answer to the tunnel counts as its refusal below.
          except urllib.error.URLError as refused:
              print("refused", url, refused.reason)
      try:
          socket.create_connection(("1.1.1.1", 443), timeout=3).close()
          print("reached direct")
      except OSError:
          print("refused direct")
      """)

    assert output =~ "reached https://example.com/"
    # Squid refuses a tunnel to a host its rules do not admit: ERR_ACCESS_DENIED.
    assert output =~ "refused https://www.iana.org/ ERR_ACCESS_DENIED"
    assert output =~ "refused direct"
  end

  # D-188's Confirmation (#1789): what EHOS holds after each command is read in EHOS, not from
  # `ehosctl`'s words.
  @tag evidence: "D-188"
  test "a developer sets, lists, agrees to, withdraws and removes a service entry with the released ehosctl" do
    terminal = developer_terminal!()
    entry = ["env", "template", "service-entry"]
    place = [@ehosctl_template, "converter", "--app", @caller]

    set = json!(terminal, entry ++ ["set" | place] ++ ["--source", @production])
    assert %{"service" => "converter", "source" => @production} = set["service_entry"]
    # The converter names a host outside: the entry copies nothing until the application agrees.
    assert set["service_entry"]["application_side"] == "waiting"

    listed = json!(terminal, entry ++ ["list", @ehosctl_template, "--app", @caller])
    assert [%{"service" => "converter", "hosts" => [_ | _] = hosts}] = listed["service_entries"]

    assert [
             %{
               "service" => "converter",
               "source" => @production,
               "set_by_id" => set_by,
               "application_agreed_by_id" => nil
             }
           ] = held()

    assert set_by == terminal.person

    # Hosts other than those the service names are refused, and nothing is agreed.
    {status, refused} =
      run(terminal, entry ++ ["agree" | place] ++ ["--host", "other.example:443", "--json"])

    assert status == 1, "agree to another host exited #{status}:\n#{shown(refused)}"
    assert %{"error" => %{"code" => "hosts_changed"}} = json(refused)
    assert [%{"application_agreed_by_id" => nil}] = held()

    agreed = json!(terminal, entry ++ ["agree" | place] ++ Enum.flat_map(hosts, &["--host", &1]))
    assert agreed["service_entry"]["application_side"] == "agreed"
    assert [%{"application_agreed_by_id" => agreed_by, "application_hosts" => kept}] = held()
    assert agreed_by == terminal.person
    assert Enum.sort(kept) == Enum.sort(hosts)

    withdrawn = json!(terminal, entry ++ ["withdraw" | place])
    assert withdrawn["service_entry"]["application_side"] == "waiting"
    assert [%{"application_agreed_by_id" => nil}] = held()

    removed = json!(terminal, entry ++ ["remove" | place])

    assert removed == %{
             "application" => @caller,
             "template" => @ehosctl_template,
             "service" => "converter"
           }

    assert held() == []
  end

  # D-188's Confirmation (#1790): the preview's own copy is what the caller reaches, at the
  # preview's address; the copy is reached from no pod of another namespace and reaches none.
  @tag evidence: "D-188"
  test "a preview made from a template gets a copy that its application reaches, and no pod of another namespace reaches or is reached by",
       %{digest: digest, image: image, namespace: production, tmp_dir: dir} do
    on_exit(fn -> governance_eval!(@script, @marker, action: "remove", ephemeral: @preview) end)

    previewed =
      governance_eval!(@script, @marker,
        action: "preview",
        template: @template,
        service: "converter",
        caller: @caller,
        production: @production,
        preview: @preview,
        image: image,
        manifest: caller_manifest()
      )

    assert previewed["caller"]["state"] == "active"
    # The build that runs in production, by its digest.
    assert [%{"image_digest" => ^digest}] = previewed["copies"]

    preview = "ehos-env-#{@preview}"
    marker = "convert-" <> Base.encode16(:crypto.strong_rand_bytes(8), case: :lower)

    converted =
      await("#{@caller} did not reach its copy of the converter in #{@preview}", 300, fn ->
        case convert_from_caller(preview, marker) do
          {:ok, output} -> output
          :error -> nil
        end
      end)

    assert converted =~ "http://converter-http.#{preview}.svc:8080"
    assert converted =~ String.upcase(marker)

    copy = service_ip!(preview)
    in_production = service_ip!(production)
    # The positive control for the copy's refusals below: a pod of production's own reaches its
    # caller there, at the address the copy is then refused. The module's other tests give and
    # withdraw the caller's address, and each rolls its pods, so the control waits for that roll
    # to end and takes the one pod left, read again on each of up to 5 tries.
    kubectl!(["-n", production, "rollout", "status", "deployment/#{@caller}", "--timeout=5m"])

    caller_in_production =
      await("no plain pod of #{production} reached #{@caller} there in 5 tries", 5, fn ->
        pod = settled!(production, @caller)
        if reached_within?(production, pod_ip(pod), dir), do: pod
      end)

    # The positive control for every probe to a pod's address below: the caller in the preview
    # opens a connection to its copy's pod, as the copy's rule admits it.
    assert answer(preview, @caller, copy) == "reached"

    # Production's caller and converter open no connection to the copy, nor does a pod of no
    # application in production or in the service's own candidate's namespace.
    assert answer(production, @caller, copy) == "blocked"
    assert answer(production, "converter", copy) == "blocked"
    assert probe(production, copy, 8080, dir, %{}, until_blocked: true) =~ "blocked"
    assert probe("ehos-env-#{@ephemeral}", copy, 8080, dir, %{}, until_blocked: true) =~ "blocked"

    # Those namespaces' own rules already refuse their pods' connections, so the copy's rule is
    # tried from a namespace with none, by a pod that carries the caller's labels: it admits the
    # caller's pods of its own namespace alone. The Kubernetes API answers that pod, so a refusal
    # is the copy's rule.
    outside =
      probe(
        "default",
        copy,
        8080,
        dir,
        %{
          "ehos.empowered.house/application" => @caller,
          "app.kubernetes.io/component" => "workload"
        },
        script: """
        if timeout 3 bash -c '< /dev/tcp/kubernetes.default.svc.cluster.local/443'; then echo control-reached; fi
        if timeout 3 bash -c '< /dev/tcp/#{copy}/8080'; then echo reached; else echo blocked; fi
        """
      )

    assert outside =~ "control-reached"
    assert outside =~ "blocked"

    # The copy opens no connection to production's caller or converter.
    assert answer(preview, "converter", pod_ip(caller_in_production)) == "blocked"
    assert answer(preview, "converter", in_production) == "blocked"

    # The caller in the preview reaches its copy, and not production's converter.
    assert answer(preview, @caller, in_production) == "blocked"

    # The same pod of production's caller, not restarted, still answered at that address after
    # the copy was refused it, so the refusal was the copy's rule, not an address no pod served.
    assert reached_within?(production, pod_ip(caller_in_production), dir)
    now = settled!(production, @caller)
    assert now["metadata"]["uid"] == caller_in_production["metadata"]["uid"]
    assert restarts(now) == restarts(caller_in_production)
  end

  # The one pod of `application` in `ns` once no other runs beside it and it is not being
  # deleted, waited for up to two minutes.
  defp settled!(ns, application) do
    await("#{application} in #{ns} did not settle to one pod", 120, fn ->
      with [pod] <- pods(ns, application),
           nil <- pod["metadata"]["deletionTimestamp"] do
        pod
      else
        _rolling -> nil
      end
    end)
  end

  defp restarts(pod), do: Enum.map(pod["status"]["containerStatuses"], & &1["restartCount"])

  # Whether a plain pod new in `ns` opens a connection to `target` on 8080 in 6 tries, about 25 s
  # at most, within probe/6's wait for it to finish: a positive control. A new pod's address
  # reaches another pod's rule only at the network controller's next sync, so it tries again
  # rather than once; a refusal is never asked this way.
  defp reached_within?(ns, target, dir) do
    probe(ns, target, 8080, dir, %{},
      script: """
      for try in $(seq 1 6); do
        if timeout 2 bash -c '< /dev/tcp/#{target}/8080'; then echo reached; exit 0; fi
        sleep 2
      done
      echo blocked
      """
    ) =~ "reached"
  end

  # A developer signed in to the released `ehosctl` in a terminal of their own, whose directory is
  # removed when the test ends: bound to deploy the converter alone, the service's side, and to
  # approve the caller's releases, the application's side.
  # `person` is their id.
  defp developer_terminal! do
    case :inet.getaddr(String.to_charlist(Cluster.host()), :inet) do
      {:ok, {127, 0, 0, 1}} -> :ok
      other -> flunk("#{Cluster.host()} resolves to #{inspect(other)}, not 127.0.0.1")
    end

    # Matched without printing it: what does not match would show the password in CI's log.
    developer =
      case governance_eval!(@script, @marker,
             action: "developer",
             caller: @caller,
             template: @ehosctl_template,
             run: System.system_time(:millisecond)
           ) do
        %{"id" => _, "email" => _, "password" => _} = made -> made
        other -> flunk("#{@script} printed #{inspect(Map.keys(other))}")
      end

    # In the repository, the user's alone, as ehosctl asks of where it keeps a sign-in.
    root =
      Path.expand("_build/cluster-tests/service-entries-#{System.unique_integer([:positive])}")

    File.mkdir_p!(root)
    File.chmod!(root, 0o700)
    on_exit(fn -> File.rm_rf!(root) end)

    terminal = terminal!(root, "developer", binary!())
    _signed_in = login!(terminal, "https://#{Cluster.host()}", developer)
    Map.put(terminal, :person, developer["id"])
  end

  # The converter's service entries on the template `ehosctl` uses, as EHOS holds them.
  defp held,
    do:
      governance_eval!(@script, @marker,
        action: "entries",
        caller: @caller,
        template: @ehosctl_template
      )

  # Whether a running pod of the caller opens a connection to the converter's pod: `reached`,
  # `blocked`, or nil while none runs or it is being replaced.
  defp caller_reaches(ns, target) do
    case pods(ns, @caller) do
      [pod | _] -> reaches(ns, pod, target)
      [] -> nil
    end
  end

  # Whether a running pod of `application` opens a connection to `target` on 8080, `reached` or
  # `blocked`, asked again of the pod running then while none answers, as while one is replaced.
  defp answer(ns, application, target) do
    await("no pod of #{application} in #{ns} answered whether it reaches #{target}", 120, fn ->
      case pods(ns, application) do
        [pod | _] -> reaches(ns, pod, target)
        [] -> nil
      end
    end)
  end

  # Whether `pod`, running, opens a connection to `target` on 8080: `reached`, `blocked`, or nil
  # when it could not be asked, as while it is being replaced.
  defp reaches(ns, pod, target) do
    case exec_python(ns, pod, """
         import socket
         try:
             socket.create_connection(("#{target}", 8080), timeout=3).close()
             print("reached")
         except OSError:
             print("blocked")
         """) do
      {output, 0} -> output |> String.split("\n", trim: true) |> List.last()
      _failed -> nil
    end
  end

  # A conversion a pod of the caller asks of the converter at the address in its environment:
  # `{:ok, output}` with the address and the answer, or :error while it has none or is refused.
  defp convert_from_caller(ns, marker) do
    with [_ | _] = running <- pods(ns, @caller),
         %{} = pod <- Enum.find(running, &given_address?/1),
         {output, 0} <-
           exec_python(ns, pod, """
           import os, urllib.request
           url = os.environ["#{@variable}"]
           print(url)
           request = urllib.request.Request(
               url + "/convert", data=b"#{marker}", headers={"x-request-id": "#{marker}"}
           )
           print(urllib.request.urlopen(request, timeout=5).read().decode())
           """) do
      {:ok, output}
    else
      _none -> :error
    end
  end

  defp given_address?(pod) do
    [container] = for c <- pod["spec"]["containers"], c["name"] == "app", do: c
    Enum.any?(container["env"] || [], &(&1["name"] == @variable))
  end

  defp exec_python(ns, pod, script),
    do:
      kubectl([
        "-n",
        ns,
        "exec",
        pod["metadata"]["name"],
        "-c",
        "app",
        "--",
        "python3",
        "-c",
        script
      ])

  test "its pod resolves names and reaches no other pod of its environment, which another pod does",
       %{namespace: ns, tmp_dir: dir} do
    target = listener!(ns, dir)

    # The positive control: a pod of the environment that is not a utility service's reaches it.
    assert probe(ns, target, 8080, dir) =~ "reached"

    pod = one_pod!(ns, "converter")

    {output, _status} =
      kubectl([
        "-n",
        ns,
        "exec",
        pod["metadata"]["name"],
        "-c",
        "app",
        "--",
        "python3",
        "-c",
        """
        import socket
        socket.getaddrinfo("kubernetes.default.svc.cluster.local", 443)
        print("dns-ok")
        try:
            socket.create_connection(("#{target}", 8080), timeout=3).close()
            print("reached")
        except OSError:
            print("blocked")
        """
      ])

    assert output =~ "dns-ok"
    assert output =~ "blocked"
    refute output =~ "reached"
  end

  # Admission holds the label as it holds the application's: a pod that sets it would lose its
  # rule to the environment's pods, and one that drops it would gain it.
  test "nobody but the operator's workloads' controllers sets or drops the label", %{
    namespace: ns,
    tmp_dir: dir
  } do
    pod = one_pod!(ns, "converter")

    labelled =
      plain_pod(
        pod,
        "labelled-#{System.unique_integer([:positive])}",
        %{@label => "service"}
      )

    {refused, status} =
      kubectl(["-n", ns, "create", "--dry-run=server", "-f", write!(labelled, dir)])

    assert status != 0
    assert refused =~ "ValidatingAdmissionPolicy 'ehos-environment-labels'"

    {refused, status} =
      kubectl([
        "-n",
        ns,
        "label",
        "pod",
        pod["metadata"]["name"],
        "#{@label}-",
        "--dry-run=server"
      ])

    assert status != 0
    assert refused =~ "ValidatingAdmissionPolicy 'ehos-environment-labels'"
  end

  defp pods(ns, application) do
    kubectl!([
      "-n",
      ns,
      "get",
      "pods",
      "-l",
      "ehos.empowered.house/application=#{application},app.kubernetes.io/component=workload",
      "--field-selector=status.phase=Running",
      "-o",
      "json"
    ])
    |> Jason.decode!()
    |> Map.fetch!("items")
  end

  defp service_ip!(ns), do: pod_ip(one_pod!(ns, "converter"))

  # The one running pod of `application`. A failure names the pods kubectl found, never their
  # JSON, whose specs reach CI's log.
  defp one_pod!(ns, application) do
    case pods(ns, application) do
      [pod] ->
        pod

      found ->
        flunk(
          "#{ns} runs #{inspect(Enum.map(found, & &1["metadata"]["name"]))} of #{application}"
        )
    end
  end

  defp pod_ip(pod), do: pod["status"]["podIP"]

  # Another pod of the environment that listens on 8080: the converter's own image, as a plain pod
  # with no workload's labels, deleted when the test ends.
  defp listener!(ns, dir) do
    pod = one_pod!(ns, "converter")
    name = "listener-#{System.unique_integer([:positive])}"
    manifest = plain_pod(pod, name, %{})

    kubectl!(["-n", ns, "create", "-f", write!(manifest, dir)])
    on_exit(fn -> kubectl(["-n", ns, "delete", "pod", name, "--wait=false"]) end)

    await("the listener in #{ns} did not run", 120, fn ->
      kubectl!(["-n", ns, "get", "pod", name, "-o", "jsonpath={.status.podIP}"])
      |> last_line() != ""
    end)

    # Its rules are in place a moment after it starts (G-23), and it listens once Python has.
    Process.sleep(5_000)
    kubectl!(["-n", ns, "get", "pod", name, "-o", "jsonpath={.status.podIP}"]) |> last_line()
  end

  # A pod of the converter's image, restricted, with `labels`, as `pod` pulls and schedules it.
  defp plain_pod(pod, name, labels) do
    [container] = pod["spec"]["containers"]

    %{
      "apiVersion" => "v1",
      "kind" => "Pod",
      "metadata" => %{"name" => name, "labels" => labels},
      "spec" =>
        %{
          "automountServiceAccountToken" => false,
          "securityContext" => %{
            "runAsNonRoot" => true,
            "runAsUser" => 65_534,
            "seccompProfile" => %{"type" => "RuntimeDefault"}
          },
          "containers" => [
            %{
              "name" => "converter",
              "image" => container["image"],
              "resources" => %{
                "requests" => %{"cpu" => "10m", "memory" => "32Mi", "ephemeral-storage" => "16Mi"},
                "limits" => %{"memory" => "128Mi", "ephemeral-storage" => "64Mi"}
              },
              "securityContext" => %{
                "allowPrivilegeEscalation" => false,
                "readOnlyRootFilesystem" => true,
                "capabilities" => %{"drop" => ["ALL"]}
              }
            }
          ]
        }
        |> Map.merge(Map.take(pod["spec"], ["imagePullSecrets", "priorityClassName"]))
    }
  end
end
