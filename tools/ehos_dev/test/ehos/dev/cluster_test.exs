defmodule Ehos.Dev.ClusterTest do
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.Dev.ClockMock
  alias Ehos.Dev.Cluster
  alias Ehos.Dev.CommandRunnerMock
  alias Ehos.Dev.LoopbackMock
  alias Ehos.Dev.OutsideDatabase
  alias EhosPlatform.Failure
  alias EhosPlatform.K3d.Definition

  doctest Cluster

  # #382: `deploy/1` writes the CA's certificate, by default to the developer's own
  # `_build/k3d/ca.crt`, so every test writes it into its own directory instead (`ca_file/0`).
  @moduletag :tmp_dir

  # What k3d prints when its load balancer cannot bind a port (#2420).
  @port_taken {"ERRO Failed Cluster Start: ... failed to bind host port for " <>
                 "0.0.0.0:443:10.248.0.2:443/tcp: address already in use\n" <>
                 "FATA Cluster creation FAILED, all changes have been rolled back!\n", 1}

  # What it prints when its rollback failed too, which leaves what it made.
  @port_taken_kept {"ERRO ... 0.0.0.0:443:10.248.0.2:443/tcp: address already in use\n" <>
                      "FATA Cluster creation FAILED, also FAILED to rollback changes!\n", 1}

  @port_hint " A port the cluster needs was taken while k3d started it. Stop whatever listens " <>
               "on it, then run this again"

  setup :verify_on_exit!

  setup %{tmp_dir: dir} do
    Process.put({__MODULE__, :ca_file}, Path.join(dir, "k3d/ca.crt"))
    Process.put({__MODULE__, :values_file}, Path.join(dir, "k3d/values.json"))
    Process.put({__MODULE__, :outside_dir}, Path.join(dir, "k3d/outside-database"))
    # D-268: the k3d configuration ehos_platform writes before it makes or deletes the cluster.
    Process.put({__MODULE__, :config_file}, Path.join(dir, "k3d/ehos.yaml"))
    # Every port the cluster publishes is free at 127.0.0.1, unless a test says otherwise.
    stub(LoopbackMock, :listen, fn _port -> :ok end)
    :ok
  end

  @digest "sha256:" <> String.duplicate("ab", 32)
  @commit String.duplicate("c0ffee12", 5)
  # A test CA, its certificate only, whose name constraints exclude every IP address, as the
  # cluster's CA's do (EhosPlatform.Install renews one that does not).
  # A CA as the installer leaves it for this cluster: permitting ehos.localhost alone, and no IP
  # address, which ehos_platform 0.5.0 checks before it goes on.
  # The image is built from the checkout's root, wherever the tests run (D-159).
  @context Ehos.Dev.path(".")
  @ca_pem File.read!(Ehos.Dev.path("test/support/fixtures/certificates/ca-ehos-localhost.pem"))
  @cert_manager "oci://quay.io/jetstack/charts/cert-manager@sha256:634dce9c13b56677a2c05e2ab76c312d0be2664022d5dd05815da67e1fd5f610"
  @trust_manager "oci://quay.io/jetstack/charts/trust-manager@sha256:ef4540d4c3b7eb8cd498e3420aa5171ccc7434b7fa5e3168f1218d22906dbecb"
  @cnpg "oci://ghcr.io/cloudnative-pg/charts/cloudnative-pg@sha256:3245fa051bb21d0dd9246272f57a2760b4234817a164a3167d2a1e7fb9f63fd9"
  @traefik "oci://ghcr.io/traefik/helm/traefik@sha256:779f04f7aa930daddba2aacf0f4a75c8d83cac477c00996372680b61fdf423aa"

  describe "cluster/1" do
    test "is ehos_platform's cluster ehos, its configuration under _build/k3d" do
      cluster = Cluster.cluster()

      assert cluster ==
               EhosPlatform.K3d.Cluster.ehos(config_file: Ehos.Dev.path("_build/k3d/ehos.yaml"))

      assert cluster.k3s == Definition.k3s()
      assert Cluster.url(cluster) == "https://ehos.localhost"
      assert Cluster.context(cluster) == "k3d-ehos"
      assert Cluster.host() == "ehos.localhost"
    end

    # #2886: k3d published the Kubernetes API on every address of the machine, on a port of its
    # choosing. #2512: 443 and the registry on 127.0.0.1 alone, so a CI runner's proxy on
    # 127.0.0.2:443 does not meet them, and the network reaches neither.
    @tag evidence: "D-268"
    test "publishes every port on 127.0.0.1 alone, the Kubernetes API's included" do
      config = EhosPlatform.K3d.Cluster.config(Cluster.cluster())

      assert config["kubeAPI"] == %{"host" => "127.0.0.1", "hostIP" => "127.0.0.1"}

      assert config["ports"] == [
               %{"port" => "127.0.0.1:443:443", "nodeFilters" => ["loadbalancer"]}
             ]

      assert config["registries"]["create"]["host"] == "127.0.0.1"
    end

    # D-268: CI's Cluster job runs the oldest Kubernetes a release names on a cluster of its own.
    test "takes another k3s, and refuses one that is not a release as rancher/k3s tags it" do
      assert Cluster.cluster(k3s: "v1.36.4-k3s1").k3s == "v1.36.4-k3s1"

      for k3s <- ["v1.36.4+k3s1", "latest", "1.36"] do
        error = assert_raise ArgumentError, fn -> Cluster.cluster(k3s: k3s) end
        assert error.message =~ "must be a release as rancher/k3s tags it"
      end
    end
  end

  describe "up/1 on a machine without the cluster" do
    test "creates it, installs CloudNativePG, cert-manager, trust-manager and Traefik, then builds, pushes and installs EHOS",
         %{tmp_dir: dir} do
      calls = mock_programs_recording(exists: false)
      ca_file = Path.join(dir, "k3d/ca.crt")
      config = config_file()

      assert up(ca_file: ca_file) ==
               {:ok,
                "EHOS is running at https://ehos.localhost (image #{@digest}). Its certificate " <>
                  "is signed by the cluster's CA, in #{ca_file}"}

      assert [
               # D-268: made by ehos_platform, from the configuration it writes, after it checked
               # the cluster's ports, and its context kept as k3d writes it.
               {"k3d", ["cluster", "list", "--output", "json"]},
               {"k3d", ["cluster", "create", "--config", ^config]},
               {"kubectl", ["config", "get-contexts", "--output=name"]},
               {"docker", ["inspect", "--format", _definition, "k3d-ehos-server-0"]},
               # D-117: refused where k3s's bundled Traefik is installed, said for the local
               # cluster, then by the prerequisites themselves; D-45, D-148: and where it
               # publishes no 443, or runs an older k3s than ehos_platform pins, before anything
               # is installed.
               {"kubectl",
                ["--context", "k3d-ehos", "get", "crd", "helmcharts.helm.cattle.io" | _]},
               {"k3d", ["cluster", "get", "ehos", "--output", "json"]},
               {"kubectl", ["--context", "k3d-ehos", "get", "nodes" | _]},
               {"kubectl",
                ["--context", "k3d-ehos", "get", "crd", "helmcharts.helm.cattle.io" | _]},
               # D-117, #828: an ExternalName Service only where EHOS makes one, before Traefik.
               {"kubectl", ["--context", "k3d-ehos", "apply", "-f", external_names]},
               {"kubectl", ["--context", "k3d-ehos", "get", "services", "--all-namespaces" | _]},
               # ehos_platform 0.10.0 makes ehos-addresses, which Traefik reads, before Traefik (#846).
               {"kubectl", ["--context", "k3d-ehos", "apply", "-f", addresses_namespace]},
               {"helm", ["list", "--namespace", "cnpg-system" | _]},
               {"helm", ["upgrade", "--install", "cnpg", @cnpg | cnpg]},
               {"helm", ["list", "--namespace", "cert-manager" | _]},
               {"helm", ["upgrade", "--install", "cert-manager", @cert_manager | cert_manager]},
               {"helm", ["list", "--namespace", "cert-manager" | _]},
               {"helm",
                ["upgrade", "--install", "trust-manager", @trust_manager | trust_manager]},
               {"helm", ["list", "--namespace", "ehos-ingress" | _]},
               # D-117: Traefik, from its chart by digest, its own CRDs applied first.
               {"helm", ["pull", @traefik, "--untar" | _]},
               {"kubectl",
                [
                  "--context",
                  "k3d-ehos",
                  "apply",
                  "--server-side",
                  "--field-manager=ehos-installer" | _
                ]},
               {"helm", ["upgrade", "--install", "traefik" | _]},
               # ehos_platform 0.11.0 (ehos-tools#429): Traefik's release has no cluster-wide
               # rights, and nothing else lets it list the cluster's Secrets or read EHOS's.
               {"kubectl",
                ["--context", "k3d-ehos", "get", "clusterrole,clusterrolebinding" | _]},
               {"kubectl", ["--context", "k3d-ehos", "auth", "can-i", "list", "secrets" | _]},
               {"kubectl", ["--context", "k3d-ehos", "auth", "can-i", "get", "secrets" | _]},
               {"kubectl", ["--context", "k3d-ehos", "get", "secret", "ehos-local-ca" | _before]},
               {"kubectl", ["--context", "k3d-ehos", "apply", "-f", local_ca]},
               {"kubectl", ["--context", "k3d-ehos", "wait" | wait_ca]},
               {"kubectl", ["--context", "k3d-ehos", "get", "secret", "ehos-local-ca" | _issued]},
               {"kubectl", ["--context", "k3d-ehos", "get", "secret", "ehos-local-ca" | _check]},
               {"kubectl", ["--context", "k3d-ehos", "delete" | old_ca]},
               {"kubectl", ["--context", "k3d-ehos", "apply", "-f", coredns_custom]},
               {"kubectl",
                ["--context", "k3d-ehos", "patch", "--type=merge", "-p", _rule_hash | coredns]},
               {"kubectl", ["--context", "k3d-ehos", "rollout", "status" | _coredns]},
               {"k3d", ["cluster", "list", "--output", "json"]},
               {"k3d", ["cluster", "get", "ehos", "--output", "json"]},
               # D-148: refused where the cluster runs an older k3s than ehos_platform pins.
               {"kubectl", ["--context", "k3d-ehos", "get", "nodes" | _]},
               {"kubectl",
                ["--context", "k3d-ehos", "get", "crd", "helmcharts.helm.cattle.io" | _]},
               {"git", ["rev-parse", "HEAD"]},
               {"git", ["status", "--porcelain", "--untracked-files=all"]},
               {"docker",
                [
                  "build",
                  "--tag",
                  "localhost:5111/ehos:dev",
                  "--build-arg",
                  "EHOS_COMMIT=" <> @commit,
                  @context
                ]},
               {"docker", ["tag", "localhost:5111/ehos:dev", "localhost:5111/ehos:dev"]},
               {"docker", ["push", "localhost:5111/ehos:dev"]},
               {"kubectl", ["--context", "k3d-ehos", "get", "secret", "ehos-local-ca" | _ca]},
               {"kubectl",
                ["--context", "k3d-ehos", "get", "secret", "ehos-pull-credential" | _pull]},
               # D-170: whether the stand-in for a database outside runs, whose entry it keeps.
               {"docker",
                [
                  "inspect",
                  "--type",
                  "container",
                  "--format",
                  "{{.State.Running}}",
                  "ehos-outside-database"
                ]},
               # #1976: whether the NATS server's claim template is one a release can upgrade.
               {"kubectl",
                [
                  "--context",
                  "k3d-ehos",
                  "-n",
                  "ehos-system",
                  "get",
                  "statefulset",
                  "ehos-nats" | _
                ]},
               {"helm", ["package", chart, "--destination", _dir]},
               # D-117: a console Certificate cert-manager made for the Ingress is handed over.
               {"kubectl",
                ["--context", "k3d-ehos", "get", "certificate", "ehos-governance-tls" | _]},
               {"helm", ["upgrade", "--install", "ehos", "/tmp/x/ehos-0.1.0.tgz" | ehos]},
               {"kubectl", ["--context", "k3d-ehos", "wait" | wait_tls]}
             ] = calls.()

      # D-92: the checkout's own chart, packaged; #220: CloudNativePG by digest.
      assert chart == Path.join(Ehos.Dev.root(), "deploy/charts/ehos")
      assert ["--namespace", "cnpg-system", "--create-namespace" | _] = cnpg

      assert "--wait" in cnpg
      assert context_of(cnpg) == "k3d-ehos"

      assert ["--namespace", "cert-manager", "--create-namespace" | _] = cert_manager
      assert "crds.enabled=true" in cert_manager
      assert "enableCertificateOwnerRef=true" in cert_manager
      assert "--wait" in cert_manager
      assert context_of(cert_manager) == "k3d-ehos"

      # D-59: its trust namespace is cert-manager's, and it writes ConfigMaps only.
      assert ["--namespace", "cert-manager" | _] = trust_manager
      assert "app.trust.namespace=cert-manager" in trust_manager
      assert "secretTargets.enabled=false" in trust_manager
      assert "--wait" in trust_manager
      assert context_of(trust_manager) == "k3d-ehos"

      # D-62: the CA is in cert-manager's namespace, behind a ClusterIssuer, and the namespaced
      # issuers a cluster made before kept in ehos-system go.
      assert ["--for=condition=Ready", "certificate/ehos-local-ca", "-n", "cert-manager" | _] =
               wait_ca

      assert old_ca == [
               "issuer/ehos-local-ca",
               "issuer/ehos-local-selfsigned",
               "certificate/ehos-local-ca",
               "secret/ehos-local-ca",
               "-n",
               "ehos-system",
               "--ignore-not-found"
             ]

      assert "--wait" in ehos
      assert context_of(ehos) == "k3d-ehos"
      assert value_of(ehos, "--namespace") == "ehos-system"
      assert "image.repository=k3d-ehos-registry.localhost:5111/ehos" in ehos
      assert "image.digest=#{@digest}" in ehos
      assert "governance.host=ehos.localhost" in ehos
      assert "governance.ingress.tls.secretName=ehos-governance-tls" in ehos

      assert "governance.ingress.annotations.cert-manager\\.io/cluster-issuer=ehos-local-ca" in ehos

      assert "environments.ingress.annotations.cert-manager\\.io/cluster-issuer=ehos-local-ca" in ehos

      assert "environments.ingress.tls=true" in ehos
      refute Enum.any?(ehos, &String.starts_with?(&1, "environments.imagePullSecret"))

      refute Enum.any?(ehos, &String.starts_with?(&1, "governance.url."))
      assert value_of(ehos, "--set-file") == "environments.caCertificate=#{ca_file}"
      # D-90: the local cluster describes itself as an installation on k3d.
      assert value_of(ehos, "--set-json") == ~s(installation={"name":"ehos","provider":"k3d"})

      assert ["--for=condition=Ready", "certificate/ehos-governance-tls", "-n", "ehos-system" | _] =
               wait_tls

      # D-79: rendered for ehos.localhost, as a server's are for its host.
      assert Path.basename(external_names) == "external-names.yaml"
      assert Path.basename(addresses_namespace) == "addresses-namespace.yaml"
      assert Path.basename(local_ca) == "local-ca.yaml"
      assert Path.basename(coredns_custom) == "coredns-custom.yaml"
      refute local_ca == "deploy/k3d/local-ca.yaml"
      # EHOS's own image comes from the cluster's registry, which needs no credential.
      refute Enum.any?(ehos, &String.starts_with?(&1, "imagePullSecrets"))

      # D-45: CoreDNS takes the rule through a rollout of its pods, which the rule's hash starts.
      assert coredns == ["-n", "kube-system", "deployment/coredns"]

      assert File.read!(ca_file) == @ca_pem

      # #1158: the chart's instances, from its values.yaml, with `shared` given more connections
      # and memory for the cluster tests, and the keeper a smaller CPU request, in a file given
      # before EHOS's own settings.
      assert value_of(ehos, "-f") == values_file()
      assert Enum.find_index(ehos, &(&1 == "-f")) < Enum.find_index(ehos, &(&1 == "--set"))

      chart =
        Ehos.Dev.path("deploy/charts/ehos/values.yaml")
        |> YamlElixir.read_from_file!()
        |> get_in(["dataResources", "postgres"])

      values = values_file() |> File.read!() |> Jason.decode!()
      written = get_in(values, ["dataResources", "postgres"])

      sized = fn
        %{"name" => "shared"} = instance ->
          instance
          |> Map.update(
            "parameters",
            %{"max_connections" => "230"},
            &Map.put(&1, "max_connections", "230")
          )
          |> Map.put("sessionConnections", 160)
          |> put_in(["resources", "limits", "memory"], "1536Mi")

        instance ->
          instance
      end

      assert written == Enum.map(chart, sized)
      # #1609: the keeper asks CI's one node for a token of CPU; Helm merges it into the chart's.
      assert values["keeper"] == %{"resources" => %{"requests" => %{"cpu" => "1m"}}}
      # #1984: the data gateway keeps 10m there, not the chart's 100m.
      assert values["gateway"] == %{"resources" => %{"requests" => %{"cpu" => "10m"}}}

      # The NATS tests' second VM in the operator's container needs room beside the operator.
      assert values["operator"] == %{"resources" => %{"limits" => %{"memory" => "512Mi"}}}

      # D-214: the MCP Inspector's built-in client, which the chart leaves off, is on. #2665: no
      # license server, so a local cluster is never registered with EmpoweredHouse's.
      assert values["governance"] == %{
               "assistants" => %{"mcpInspector" => true},
               "license" => %{"serverUrl" => ""}
             }

      # D-206: the cluster tests run the NATS server, which the chart leaves off, on a small volume.
      assert values["events"] == %{
               "enabled" => true,
               "nats" => %{"storageSize" => "1Gi"},
               "streams" => %{"maxBytes" => 8_388_608}
             }

      # #919: an environment's container that asks for no CPU gets 10m, its other defaults the
      # chart's.
      chart_environments =
        Ehos.Dev.path("deploy/charts/ehos/values.yaml")
        |> YamlElixir.read_from_file!()
        |> Map.fetch!("environments")

      small = fn limits ->
        Enum.map(limits, &put_in(&1, ["defaultRequest", "cpu"], "10m"))
      end

      assert values["environments"] == %{
               "limits" => small.(chart_environments["limits"]),
               "ephemeral" => %{"limits" => small.(chart_environments["ephemeral"]["limits"])}
             }

      for limits <- [
            values["environments"]["limits"],
            values["environments"]["ephemeral"]["limits"]
          ],
          item <- limits,
          do: assert(item["defaultRequest"]["cpu"] == "10m")
    end

    test "refuses to start when a port the cluster needs is taken, and says which" do
      mock_programs_recording(exists: false)

      stub(LoopbackMock, :listen, fn
        443 -> {:error, :eaddrinuse}
        _port -> :ok
      end)

      stub(LoopbackMock, :connect, fn 443 -> :ok end)

      assert {:error, message} = up(loopback: LoopbackMock)
      assert message =~ "Port 443 is in use, or could not be checked"
    end

    # #2420: the port was free when it was checked, and taken when k3d's load balancer bound it.
    test "makes the cluster again when a port was taken while k3d started it, then goes on", %{
      tmp_dir: dir
    } do
      calls = mock_programs_recording(exists: false, create: [@port_taken, @port_taken])
      expect(ClockMock, :sleep, 2, fn 10_000 -> :ok end)

      assert up(
               clock: ClockMock,
               progress: progress_to(self()),
               ca_file: Path.join(dir, "ca.crt")
             ) ==
               running(Path.join(dir, "ca.crt"))

      assert Enum.count(calls.(), &match?({"k3d", ["cluster", "create" | _]}, &1)) == 3

      assert_received {:progress,
                       {:warning, "A port the cluster needs was taken while k3d started it",
                        "k3d removed what it made. Trying again in 10 seconds (attempt 2 of 3)."}}
    end

    test "says k3d's failure when the port stays taken, after three tries" do
      calls =
        mock_programs_recording(exists: false, create: [@port_taken, @port_taken, @port_taken])

      expect(ClockMock, :sleep, 2, fn 10_000 -> :ok end)

      assert up(clock: ClockMock) ==
               {:error,
                %Failure{
                  said: "`k3d` failed with exit status 1." <> @port_hint,
                  tool_output: [{"k3d", elem(@port_taken, 0)}]
                }}

      assert Enum.count(calls.(), &match?({"k3d", ["cluster", "create" | _]}, &1)) == 3
      refute Enum.any?(calls.(), &match?({"helm", _}, &1))
    end

    test "does not try again when k3d could not roll back what it made" do
      calls = mock_programs_recording(exists: false, create: [@port_taken_kept])

      assert up(clock: ClockMock) ==
               {:error,
                %Failure{
                  said:
                    "`k3d` failed with exit status 1. A port the cluster needs was taken while " <>
                      "k3d started it, and k3d could not remove what it made. Run " <>
                      "`mix ehos.cluster down`, stop whatever listens on the port, then run " <>
                      "this again",
                  tool_output: [{"k3d", elem(@port_taken_kept, 0)}]
                }}

      assert Enum.count(calls.(), &match?({"k3d", ["cluster", "create" | _]}, &1)) == 1
    end

    test "does not try again when k3d fails for another reason" do
      calls = mock_programs_recording(exists: false, create: [{"no space left on device\n", 1}])

      assert up(clock: ClockMock) ==
               {:error,
                %Failure{
                  said: "`k3d` failed with exit status 1.",
                  tool_output: [{"k3d", "no space left on device\n"}]
                }}

      assert Enum.count(calls.(), &match?({"k3d", ["cluster", "create" | _]}, &1)) == 1
    end

    test "stops at the first step that fails, with its output" do
      calls = mock_programs_recording(exists: false, fail: {"helm", "upgrade"})

      assert up() ==
               {:error,
                %Failure{
                  said: "`helm` failed with exit status 1.",
                  tool_output: [{"helm", "boom\n"}]
                }}

      refute Enum.any?(calls.(), &match?({"docker", ["build" | _]}, &1))
    end
  end

  describe "up/1 with a release to upgrade from" do
    @release_image "ghcr.io/empoweredhouse/ehos@sha256:" <> String.duplicate("6", 64)
    @release_chart "oci://ghcr.io/empoweredhouse/charts/ehos@sha256:" <>
                     String.duplicate("c", 64)

    test "installs the release from GHCR by digest, invites the administrator, then upgrades it to the build" do
      mock_latest_release()
      calls = mock_programs_recording(exists: false)

      assert from_release() == running(ca_file())
      calls = calls.()

      # Asked whether EHOS is there before anything is installed, after the cluster is made.
      assert Enum.find_index(
               calls,
               &match?({"kubectl", [_, _, "-n", _, "get", "deployment/" <> _]}, &1)
             ) <
               Enum.find_index(calls, &match?({"helm", ["upgrade", "--install", "cnpg" | _]}, &1))

      [release_install, build_install] =
        for {"helm", ["upgrade", "--install", "ehos", _package | args]} <- calls, do: args

      # The pull credential, then the chart pulled by its digest with it, then installed.
      assert Enum.any?(calls, &match?({"kubectl", [_, _, "apply", "--server-side" | _]}, &1))

      assert [{"helm", ["pull", @release_chart, "--destination", _dir, "--registry-config", _]}] =
               for(
                 {"helm", ["pull", "oci://ghcr.io/empoweredhouse/" <> _ | _]} = call <- calls,
                 do: call
               )

      assert "image.repository=ghcr.io/empoweredhouse/ehos" in release_install
      assert ("image.digest=sha256:" <> String.duplicate("6", 64)) in release_install
      assert "imagePullSecrets[0].name=ehos-pull-credential" in release_install

      # D-171: ehos-data, where the release's keeper pulls its image, holds the credential first,
      # copied once: the build, from the cluster's registry, pulls with none.
      assert [copied] =
               for(
                 {{"kubectl",
                   [_, _, "annotate", "secret", "ehos-pull-credential", "-n", "ehos-data" | _]},
                  index} <- Enum.with_index(calls),
                 do: index
               )

      assert copied <
               Enum.find_index(calls, &match?({"helm", ["upgrade", "--install", "ehos" | _]}, &1))

      # #1158: the release gets the build's values for `shared`, so the upgrade does not restart it.
      assert value_of(release_install, "-f") == values_file()
      assert value_of(build_install, "-f") == values_file()

      assert ~s(installed={"chart":"#{@release_chart}","image":"#{@release_image}","version":"0.17.0"}) in release_install

      # The invitation, its link kept out of the output.
      assert [script] =
               for(
                 {"kubectl",
                  [_, _, "-n", "ehos-system", "exec", "deployment/ehos-governance" | rest]} <-
                   calls,
                 do: List.last(rest)
               )

      assert script =~ ~s|:ok = Ehos.Release.invite("administrator@ledger.test")|
      assert script =~ "Process.group_leader(self(), discarded)"

      # Then the build, from the cluster's registry, over it.
      assert "image.repository=k3d-ehos-registry.localhost:5111/ehos" in build_install
      refute Enum.any?(build_install, &String.starts_with?(&1, "installed="))

      assert Enum.find_index(calls, &match?({"kubectl", [_, _, "-n", _, "exec" | _]}, &1)) <
               Enum.find_index(calls, &match?({"docker", ["build" | _]}, &1))
    end

    test "reads the release with the first token set, and pulls with GHCR_TOKEN" do
      mock_latest_release()
      calls = mock_programs_recording(exists: false)

      env = %{
        "GHCR_USERNAME" => "octocat",
        "GHCR_TOKEN" => " ghs_job\n",
        "EHOS_RELEASE_TOKEN" => "ghs_release"
      }

      assert from_release(env: env) == running(ca_file())

      assert_received {:github, "/repos/EmpoweredHouse/eh-os/releases/latest",
                       ["Bearer ghs_release"]}

      # GHCR_TOKEN, trimmed, is the pull credential, written from a file: not on a command line.
      refute Enum.any?(calls.(), fn {_program, args} -> Enum.any?(args, &(&1 =~ "ghs_")) end)

      mock_latest_release()
      mock_programs_recording(exists: false)

      assert from_release(
               env: Map.merge(env, %{"EHOS_RELEASE_TOKEN" => " ", "GITHUB_TOKEN" => "ghs_env\n"})
             ) ==
               running(ca_file())

      assert_received {:github, "/repos/EmpoweredHouse/eh-os/releases/latest", ["Bearer ghs_env"]}

      mock_latest_release()
      mock_programs_recording(exists: false)
      assert from_release() == running(ca_file())

      assert_received {:github, "/repos/EmpoweredHouse/eh-os/releases/latest",
                       ["Bearer gho_from_gh"]}
    end

    test "takes the GitHub CLI's token from among the warnings it prints" do
      mock_latest_release()
      output = "! a warning first\ngho_abc123\nA new release of gh is available: 2.0.0\n"
      mock_programs_recording(exists: false, gh: {output, 0})

      assert from_release() == running(ca_file())

      assert_received {:github, "/repos/EmpoweredHouse/eh-os/releases/latest",
                       ["Bearer gho_abc123"]}
    end

    test "refuses without a token for eh-os's release before making the cluster" do
      for gh <- [
            {"", 1},
            {"no oauth token found for github.com\n", 1},
            {"\n", 0},
            {"not a token\n", 0},
            {:error, :not_found}
          ] do
        calls = mock_programs_recording(exists: false, gh: gh)

        assert {:error, message} = from_release()
        assert message =~ "Set EHOS_RELEASE_TOKEN to a GitHub token that reads it"
        assert calls.() == [{"gh", ["auth", "token"]}]
      end
    end

    # #890's review: ehos_platform 0.10.0's Traefik reads no route an EHOS before 0.17.0 keeps (#846).
    test "refuses a release the cluster's Traefik cannot serve, before installing anything" do
      mock_latest_release("0.16.0")
      calls = mock_programs_recording(exists: false)

      assert {:error, message} = from_release()
      assert message =~ "Install 0.17.0 or later"
      refute Enum.any?(calls.(), &match?({"k3d", ["cluster", "create" | _]}, &1))
      refute Enum.any?(calls.(), &match?({"helm", _}, &1))
    end

    test "refuses where kubectl cannot say whether EHOS is installed, before installing anything" do
      mock_latest_release()
      calls = mock_programs_recording(exists: true, installed: :unreachable)

      assert {:error, message} = from_release()
      assert message =~ "kubectl could not say whether EHOS is installed"
      refute Enum.any?(calls.(), &match?({"helm", _}, &1))
    end

    test "refuses a cluster where EHOS is installed, before installing anything" do
      mock_latest_release()
      calls = mock_programs_recording(exists: true, installed: true)

      assert {:error, message} = from_release()

      assert message =~
               "EHOS is installed in the cluster: --from-release starts from a new one"

      refute Enum.any?(calls.(), &match?({"helm", _}, &1))
    end

    test "refuses without GHCR_USERNAME and GHCR_TOKEN before making the cluster" do
      calls = mock_programs_recording(exists: false)

      for env <- [
            %{"GHCR_TOKEN" => "ghs_job"},
            %{"GHCR_USERNAME" => "octocat", "GHCR_TOKEN" => " \n"}
          ] do
        assert {:error, message} = from_release(env: env)
        assert message =~ "set GHCR_USERNAME and GHCR_TOKEN"
        assert message =~ "read:packages alone"
      end

      assert calls.() == []
    end
  end

  describe "up/1 on a machine with a cluster from before D-45" do
    test "refuses it, since it publishes no 443, before installing anything" do
      calls = mock_programs_recording(exists: true, published: [8080])

      assert {:error, message} = up()

      assert message ==
               "The cluster ehos does not publish port 443: it was made before EHOS was " <>
                 "served at https://ehos.localhost (eh-os D-45). Run `mix ehos.cluster down`, " <>
                 "then `mix ehos.cluster up`"

      refute Enum.any?(calls.(), &match?({"helm", _}, &1))
    end
  end

  describe "up/1 when k3d's description cannot be read" do
    test "says so, instead of calling the cluster one from before D-45" do
      mock_k3d_describing("[]")

      assert up() == {:error, "`k3d cluster get` did not describe a load balancer:\n[]"}
    end
  end

  describe "up/1 on the k3s it is asked for" do
    # D-268: CI's shard of the oldest Kubernetes a release names makes its cluster on that k3s, and
    # every check of `up` and of the deploy after it holds the node to it, not to the pin.
    @tag evidence: "D-268"
    test "writes it into the configuration, and holds the node to it", %{tmp_dir: dir} do
      calls = mock_programs_recording(exists: false, k3s_running: "v1.36.4+k3s1")

      assert up(k3s: "v1.36.4-k3s1", ca_file: Path.join(dir, "ca.crt")) ==
               running(Path.join(dir, "ca.crt"))

      config = config_file() |> File.read!() |> Jason.decode!()
      assert config["image"] == "rancher/k3s:v1.36.4-k3s1"
      assert config["kubeAPI"] == %{"host" => "127.0.0.1", "hostIP" => "127.0.0.1"}
      assert Enum.count(calls.(), &match?({"kubectl", [_, _, "get", "nodes" | _]}, &1)) == 2
    end

    test "is refused by deploy on its own, which holds the node to the pin" do
      mock_programs_recording(exists: true, k3s_running: "v1.36.4+k3s1")

      assert {:error, message} = deploy()
      assert message =~ "runs k3s v1.36.4+k3s1, older than the v1.37.1-k3s1"
    end

    test "is refused by deploy even when deploy is given the k3s, which only up takes" do
      mock_programs_recording(exists: true, k3s_running: "v1.36.4+k3s1")

      assert {:error, message} = deploy(k3s: "v1.36.4-k3s1")
      assert message =~ "runs k3s v1.36.4+k3s1, older than the v1.37.1-k3s1"
    end
  end

  describe "a cluster made with an earlier definition" do
    # #2886: a cluster made from deploy/k3d/ehos.yaml published its Kubernetes API on every
    # address of the machine, and k3d cannot change that in a cluster that exists.
    @tag evidence: "D-268"
    test "is said, with what it lacks and how to make it again, and kept", %{tmp_dir: dir} do
      mock_programs_recording(exists: true, definition: "")

      assert up(progress: progress_to(self()), ca_file: Path.join(dir, "ca.crt")) ==
               running(Path.join(dir, "ca.crt"))

      assert_received {:progress,
                       {:warning, "The cluster ehos was made with an earlier definition", detail}}

      assert detail ==
               "It lacks the Kubernetes API published on 127.0.0.1 alone, and not on every " <>
                 "address of this computer. Run `mix ehos.cluster down`, then " <>
                 "`mix ehos.cluster up`, to make it again: that deletes what it holds."

      # Once, before anything is installed, not again before the build.
      refute_received {:progress, {:warning, "The cluster ehos was made with" <> _, _detail}}
    end

    test "is not said for one made with the definition ehos_platform has now", %{tmp_dir: dir} do
      mock_programs_recording(exists: true)

      assert up(progress: progress_to(self()), ca_file: Path.join(dir, "ca.crt")) ==
               running(Path.join(dir, "ca.crt"))

      refute_received {:progress, {:warning, "The cluster ehos was made with" <> _, _detail}}
    end
  end

  describe "up/1 on a machine with the cluster" do
    test "keeps it, without checking its ports", %{tmp_dir: dir} do
      calls = mock_programs_recording(exists: true)

      stub(LoopbackMock, :listen, fn _port -> flunk("checked a port") end)

      assert up(loopback: LoopbackMock, ca_file: Path.join(dir, "ca.crt")) ==
               running(Path.join(dir, "ca.crt"))

      refute Enum.any?(calls.(), &match?({"k3d", ["cluster", "create" | _]}, &1))
    end

    test "refuses one created before EHOS installed its own Traefik, and says how to make it again",
         %{tmp_dir: dir} do
      calls = mock_programs_recording(exists: true, bundled_traefik: true)

      assert {:error, message} = up(ca_file: Path.join(dir, "ca.crt"))
      assert message =~ "runs k3s's Traefik"
      assert message =~ "`mix ehos.cluster down`, then `mix ehos.cluster up`"
      refute Enum.any?(calls.(), &match?({"helm", _}, &1))
    end
  end

  # #1976: 0.33.0 labelled the claim template with the chart's version, which no upgrade may change.
  describe "deploy/1 over a NATS server from EHOS 0.33.0" do
    test "makes its StatefulSet again, its pods and volumes kept, before the chart" do
      calls = mock_programs_recording(exists: true, nats_version: "template-version=0.33.0")

      assert {:ok, _running} = deploy()

      kubectl = for {"kubectl", [_, _, "-n", "ehos-system" | rest]} <- calls.(), do: rest

      assert ["delete", "statefulset", "ehos-nats", "--cascade=orphan", "--ignore-not-found"] in kubectl

      programs = Enum.map(calls.(), fn {program, args} -> {program, Enum.take(args, 6)} end)

      assert Enum.find_index(
               programs,
               &match?({"kubectl", [_, _, _, _, "delete", "statefulset"]}, &1)
             ) <
               Enum.find_index(
                 programs,
                 &match?({"helm", ["upgrade", "--install", "ehos" | _]}, &1)
               )
    end

    test "leaves one whose template keeps, or none, whatever kubectl warns of" do
      calls =
        mock_programs_recording(
          exists: true,
          nats_version:
            "E1129 memcache.go:265] couldn't get resource list for metrics.k8s.io/v1beta1\n" <>
              "template-version="
        )

      assert {:ok, _running} = deploy()

      refute Enum.any?(
               calls.(),
               &match?({"kubectl", [_, _, "-n", _, "delete", "statefulset" | _]}, &1)
             )
    end
  end

  describe "deploy/1 to a cluster created before EHOS installed its own Traefik" do
    # D-117 (#762): deployed to, its applications would admit a Traefik in ehos-ingress that is
    # not there, while k3s's in kube-system went on serving the console.
    test "is refused before the build, with what to do", %{tmp_dir: dir} do
      calls = mock_programs_recording(exists: true, bundled_traefik: true)

      assert {:error, message} = deploy(ca_file: Path.join(dir, "ca.crt"))
      assert message =~ "`mix ehos.cluster down`, then `mix ehos.cluster up`"
      refute Enum.any?(calls.(), &match?({"docker", _}, &1))
      refute Enum.any?(calls.(), &match?({"helm", _}, &1))
    end

    test "stops when the cluster cannot be asked, rather than taking it for one without", %{
      tmp_dir: dir
    } do
      calls = mock_programs_recording(exists: true, fail: {"kubectl", "--context"})

      assert deploy(ca_file: Path.join(dir, "ca.crt")) ==
               {:error,
                %Failure{
                  said: "`kubectl` failed with exit status 1.",
                  tool_output: [{"kubectl", "boom\n"}]
                }}

      refute Enum.any?(calls.(), &match?({"docker", _}, &1))
    end
  end

  describe "deploy/1 to a cluster created on an older k3s than ehos_platform pins" do
    # D-148 (#923): k3d cannot move a cluster to another image, and on Kubernetes 1.36 a policy
    # made again refuses every new environment's pods until the API server restarts.
    test "is refused before the build, naming both versions and what to do", %{tmp_dir: dir} do
      calls = mock_programs_recording(exists: true, k3s_running: "v1.36.4+k3s1")

      assert {:error, message} = deploy(ca_file: Path.join(dir, "ca.crt"))
      assert message =~ "runs k3s v1.36.4+k3s1, older than the v1.37.1-k3s1"
      assert message =~ "`mix ehos.cluster down`, then `mix ehos.cluster up`"
      refute Enum.any?(calls.(), &match?({"docker", _}, &1))
      refute Enum.any?(calls.(), &match?({"helm", _}, &1))
    end

    test "is refused by up too, before anything is installed", %{tmp_dir: dir} do
      calls = mock_programs_recording(exists: true, k3s_running: "v1.36.4+k3s1")

      assert {:error, message} = up(ca_file: Path.join(dir, "ca.crt"))
      assert message =~ "older than the v1.37.1-k3s1"
      refute Enum.any?(calls.(), &match?({"helm", _}, &1))
      refute Enum.any?(calls.(), &match?({"kubectl", [_, _, "apply" | _]}, &1))
    end

    test "is refused when no node says which k3s it runs, or one says what is not a release", %{
      tmp_dir: dir
    } do
      for {running, said} <- [{"", "No node"}, {"v1.37.1+k3s1 latest", ~s("latest")}] do
        calls = mock_programs_recording(exists: true, k3s_running: running)

        assert {:error, message} = deploy(ca_file: Path.join(dir, "ca.crt"))
        assert message =~ said
        refute Enum.any?(calls.(), &match?({"docker", _}, &1))
      end
    end

    test "goes on where it runs the pinned release, another revision of it, or a newer one", %{
      tmp_dir: dir
    } do
      for running <- ["v1.37.1+k3s1", "v1.37.1+k3s2", "v1.38.0+k3s1"] do
        calls = mock_programs_recording(exists: true, k3s_running: running)

        assert deploy(ca_file: Path.join(dir, "ca.crt")) == running(Path.join(dir, "ca.crt"))
        assert Enum.any?(calls.(), &match?({"docker", ["build" | _]}, &1)), running
      end
    end
  end

  describe "ca_certificate/1" do
    test "reads only the certificate from the CA's secret, in the cluster's context" do
      calls = mock_programs_recording(exists: true)

      assert Cluster.ca_certificate(runner: CommandRunnerMock) == {:ok, @ca_pem}

      assert [{"kubectl", args}] = calls.()

      assert args == [
               "--context",
               "k3d-ehos",
               "get",
               "secret",
               "ehos-local-ca",
               "-n",
               "cert-manager",
               "-o",
               "jsonpath={.data.ca\\.crt}"
             ]
    end

    test "reads the value past a warning kubectl prints first" do
      mock_programs_recording(
        exists: true,
        ca_output: "Warning: something is deprecated\n" <> Base.encode64(@ca_pem)
      )

      assert Cluster.ca_certificate(runner: CommandRunnerMock) == {:ok, @ca_pem}
    end

    test "fails when the secret holds no certificate" do
      mock_programs_recording(exists: true, ca_output: Base.encode64("not a certificate"))

      assert Cluster.ca_certificate(runner: CommandRunnerMock) ==
               {:error, "The secret ehos-local-ca holds no CA certificate"}
    end

    test "says to run up when the secret is not where D-62 keeps it" do
      mock_kubectl({~s|Error from server (NotFound): secrets "ehos-local-ca" not found\n|, 1})

      assert {:error, message} = Cluster.ca_certificate(runner: CommandRunnerMock)
      assert message =~ "a cluster made before D-62 keeps it in ehos-system"
      assert message =~ "Run `mix ehos.cluster up` once"
    end

    test "fails with kubectl's output when the secret is missing" do
      mock_programs_recording(exists: true, fail: {"kubectl", "--context"})

      assert {:error, message} = Cluster.ca_certificate(runner: CommandRunnerMock)
      assert message =~ "`kubectl` failed with exit status 1:\nboom"
    end
  end

  describe "up/1 without a release to upgrade from" do
    test "asks the GitHub CLI for no token" do
      calls = mock_programs_recording(exists: false)

      assert up() == running(ca_file())
      refute {"gh", ["auth", "token"]} in calls.()
    end
  end

  describe "deploy/1" do
    test "turns the role ei on, whose keys the chart makes (D-EI)" do
      mock_programs_recording(exists: true)

      assert deploy() == running(ca_file())
      assert %{"ei" => %{"enabled" => true}} = values_file() |> File.read!() |> Jason.decode!()
    end

    test "gives environments the pull credential the developer made in ehos-system (D-55)", %{
      tmp_dir: dir
    } do
      calls = mock_programs_recording(exists: true, pull_credential: true)

      assert deploy(ca_file: Path.join(dir, "ca.crt")) == running(Path.join(dir, "ca.crt"))

      assert [ehos] =
               for({"helm", ["upgrade", "--install", "ehos" | args]} <- calls.(), do: args)

      assert "environments.imagePullSecret=ehos-pull-credential" in ehos
    end

    # D-170: Helm replaces a list whole, so a deploy keeps the stand-in's entry once listed.
    test "keeps the database outside the installation that outside-database listed", %{
      tmp_dir: dir
    } do
      entry = OutsideDatabase.entry("a CA", "172.18.255.240/28")
      File.mkdir_p!(outside_dir())
      File.write!(Path.join(outside_dir(), "values.json"), Jason.encode!(entry))
      mock_programs_recording(exists: true, outside_running: true)

      assert deploy(ca_file: Path.join(dir, "ca.crt")) == running(Path.join(dir, "ca.crt"))

      written = values_file() |> File.read!() |> Jason.decode!() |> Map.fetch!("dataResources")
      assert written["external"] == entry["dataResources"]["external"]
      assert [_ | _] = written["postgres"]
    end

    # D-91, #366: GET /api/v1 and `ehosctl versions` tell one local build from another.
    test "builds the image with the commit of a checkout that is that commit", %{tmp_dir: dir} do
      calls = mock_programs_recording(exists: true)

      assert deploy(ca_file: Path.join(dir, "ca.crt")) == running(Path.join(dir, "ca.crt"))
      assert ["EHOS_COMMIT=" <> @commit] = build_args(calls.())
    end

    test "names no commit for a checkout with changes, and says so", %{tmp_dir: dir} do
      for git_status <- [{" M lib/ehos.ex\n", 0}, {"?? lib/new_file.ex\n", 0}] do
        calls = mock_programs_recording(exists: true, git_status: git_status)

        assert deploy(ca_file: Path.join(dir, "ca.crt"), progress: progress_to(self())) ==
                 running(Path.join(dir, "ca.crt"))

        assert build_args(calls.()) == []

        assert_received {:progress,
                         {:step, "The checkout has changes, so the image names no commit"}}
      end
    end

    test "names no commit when git cannot say which the checkout is, and says so",
         %{tmp_dir: dir} do
      for head <- [
            {"fatal: not a git repository\n", 128},
            {"warning: refname 'HEAD' is ambiguous.\n#{@commit}\n", 0},
            {:error, :not_found}
          ] do
        calls = mock_programs_recording(exists: true, head: head)

        assert deploy(ca_file: Path.join(dir, "ca.crt"), progress: progress_to(self())) ==
                 running(Path.join(dir, "ca.crt"))

        assert build_args(calls.()) == []
        assert_received {:progress, {:step, "git did not say which commit the checkout is" <> _}}
      end
    end

    # #382: a test's deploy never writes the developer's own CA certificate.
    test "writes the CA's certificate into the test's own directory, not _build/k3d/ca.crt" do
      before = File.read(Cluster.ca_file())
      calls = mock_programs_recording(exists: true)

      assert deploy() == running(ca_file())

      assert File.read!(ca_file()) == @ca_pem
      assert File.read(Cluster.ca_file()) == before

      # The path the chart is given is the one written: the test's own.
      [ehos] = for {"helm", ["upgrade", "--install", "ehos" | args]} <- calls.(), do: args
      assert value_of(ehos, "--set-file") == "environments.caCertificate=#{ca_file()}"
    end

    test "stops when the cluster cannot say whether it holds the pull credential (ehos-tools#174)" do
      calls = mock_programs_recording(exists: true, pull_credential: :unreachable)

      assert {:error, message} =
               Cluster.deploy(runner: CommandRunnerMock, ca_file: ca_file())

      assert message =~ "kubectl could not say whether ehos-system holds the pull credential"
      refute Enum.any?(calls.(), &match?({"helm", ["upgrade" | _]}, &1))
    end

    test "refuses a cluster from before D-45 before building" do
      calls = mock_programs_recording(exists: true, published: [8080])

      assert deploy() ==
               {:error,
                "The cluster ehos does not publish port 443: it was made before EHOS was " <>
                  "served at https://ehos.localhost (eh-os D-45). Run `mix ehos.cluster down`, " <>
                  "then `mix ehos.cluster up`"}

      refute Enum.any?(calls.(), &match?({"docker", ["build" | _]}, &1))
    end

    test "refuses before building when there is no cluster" do
      calls = mock_programs_recording(exists: false)

      assert deploy() == {:error, "There is no cluster ehos. Run `mix ehos.cluster up`"}

      refute Enum.any?(calls.(), &match?({"docker", _}, &1))
    end

    test "fails when docker push reports no digest" do
      mock_programs_recording(exists: true, push_output: "pushed\n")

      assert {:error, message} = deploy()
      assert to_string(message) =~ "did not report a digest"
    end

    test "says how to find a missing tool" do
      mock_programs_without_docker()

      assert deploy() == {:error, "`docker` is not installed, or not on the PATH"}
    end
  end

  describe "down/1" do
    test "deletes the cluster and the registry created with it, once confirmed" do
      mock_cluster_list(~s([{"name":"other"},{"name":"ehos"}]))
      mock_cluster_delete()

      confirm = fn consequences ->
        send(self(), {:asked, consequences})
        true
      end

      assert Cluster.down(
               config_file: config_file(),
               runner: CommandRunnerMock,
               outside_database_dir: outside_dir(),
               confirm: confirm
             ) ==
               {:ok, "The cluster ehos and its registry are deleted"}

      assert_received {:asked, consequences}
      assert consequences =~ "the cluster ehos and its registry k3d-ehos-registry.localhost"
      assert consequences =~ "every application deployed there with its data"
      assert consequences =~ "Nothing outside this machine is touched"
    end

    test "keeps the cluster when the deletion is not confirmed" do
      mock_cluster_list(~s([{"name":"ehos"}]))

      assert Cluster.down(
               config_file: config_file(),
               runner: CommandRunnerMock,
               outside_database_dir: outside_dir(),
               confirm: fn _consequences -> false end
             ) ==
               {:error,
                "The cluster ehos is kept. Run `mix ehos.cluster down --yes` to delete it " <>
                  "without being asked"}
    end

    test "keeps the cluster when it is given no way to confirm" do
      mock_cluster_list(~s([{"name":"ehos"}]))

      assert Cluster.down(
               config_file: config_file(),
               runner: CommandRunnerMock,
               outside_database_dir: outside_dir()
             ) ==
               {:error,
                "The cluster ehos is kept. Run `mix ehos.cluster down --yes` to delete it " <>
                  "without being asked"}
    end

    test "asks nothing and deletes nothing when k3d lists no such cluster" do
      mock_cluster_list(~s(WARN[0000] a warning k3d merged in\n[{"name":"other"}]\n))

      assert Cluster.down(
               config_file: config_file(),
               runner: CommandRunnerMock,
               outside_database_dir: outside_dir(),
               confirm: fn _ -> flunk("asked") end
             ) ==
               {:ok, "There is no cluster ehos; nothing is deleted"}
    end

    test "says why when k3d cannot list its clusters, and deletes nothing" do
      # What k3d 5.9 prints with Docker stopped, where `k3d cluster get` says "No nodes found".
      mock_cluster_list(
        "FATA[0000] runtime failed to list nodes: ... Cannot connect to the Docker daemon at " <>
          "unix:///var/run/docker.sock. Is the docker daemon running?\n",
        1
      )

      assert {:error, message} =
               Cluster.down(
                 config_file: config_file(),
                 runner: CommandRunnerMock,
                 outside_database_dir: outside_dir(),
                 confirm: fn _ -> flunk("asked") end
               )

      assert to_string(message) =~ "Cannot connect to the Docker daemon"
    end

    test "says that k3d is missing, and deletes nothing" do
      mock_k3d_missing()

      assert Cluster.down(
               config_file: config_file(),
               runner: CommandRunnerMock,
               outside_database_dir: outside_dir(),
               confirm: fn _ -> flunk("asked") end
             ) ==
               {:error, "`k3d` is not installed, or not on the PATH"}
    end
  end

  describe "status/1" do
    test "shows EHOS's pods in the cluster's own context" do
      mock_cluster_list(~s([{"name": "ehos"}]))
      mock_pods("ehos-governance-1   1/1   Running\n")

      assert Cluster.status(runner: CommandRunnerMock) ==
               {:ok, "https://ehos.localhost\nehos-governance-1   1/1   Running\n"}
    end

    test "says how to create the cluster when there is none" do
      mock_cluster_list("[]")

      assert Cluster.status(runner: CommandRunnerMock) ==
               {:ok, "There is no cluster ehos. Run `mix ehos.cluster up`"}
    end
  end

  describe "push_image/4" do
    test "tags the image for the cluster's registry, pushes it, and answers the digest" do
      cluster = Cluster.cluster(config_file: config_file())
      tag = "localhost:5111/events-a:dev"

      expect(CommandRunnerMock, :run, fn "docker",
                                         ["tag", "ehos-events/events-a:closing", ^tag] ->
        {"", 0}
      end)

      expect(CommandRunnerMock, :run, fn "docker", ["push", ^tag] ->
        {"dev: digest: #{@digest} size: 1234\n", 0}
      end)

      assert Cluster.push_image(cluster, "events-a", "ehos-events/events-a:closing",
               runner: CommandRunnerMock
             ) == {:ok, @digest}
    end

    test "says what docker said when the image is not there to tag" do
      cluster = Cluster.cluster(config_file: config_file())

      expect(CommandRunnerMock, :run, fn "docker", ["tag" | _args] ->
        {"Error response from daemon: No such image", 1}
      end)

      assert {:error, message} =
               Cluster.push_image(cluster, "events-a", "ehos-events/events-a:closing",
                 runner: CommandRunnerMock
               )

      assert to_string(message) =~ "No such image"
    end
  end

  describe "start/1" do
    test "starts the cluster, and installs nothing when the API server kept its address" do
      calls = mock_programs_recording(exists: true)

      assert start() == {:ok, "The cluster ehos is running. EHOS is at https://ehos.localhost"}

      # The load balancer first, so the node does not take its address.
      assert [{"docker", ["start", "k3d-ehos-serverlb"]}, {"k3d", ["cluster", "start", "ehos"]}] =
               Enum.filter(
                 calls.(),
                 &(match?({_, ["start" | _]}, &1) or
                     match?({"k3d", ["cluster", "start" | _]}, &1))
               )

      refute Enum.any?(calls.(), &match?({"helm", ["upgrade" | _]}, &1))
    end

    test "installs the chart again with the image that runs when the API server moved" do
      stub(ClockMock, :sleep, fn 2_000 -> :ok end)

      # The Service names the old address beside the new one, then the new one alone.
      calls =
        mock_programs_recording(
          exists: true,
          node_address: "192.168.107.2",
          slices: [["192.168.107.3", "192.168.107.2"], ["192.168.107.2"]]
        )

      assert start(progress: progress_to(self()), clock: ClockMock) == running(ca_file())

      assert [ehos] =
               for({"helm", ["upgrade", "--install", "ehos" | args]} <- calls.(), do: args)

      assert Enum.any?(ehos, &String.contains?(&1, @digest))
      refute Enum.any?(calls.(), &match?({"docker", ["build" | _]}, &1))

      assert_received {:progress,
                       {:step, "The API server is now at 192.168.107.2/32, which EHOS's" <> _}}
    end

    test "waits for the API server, whatever k3d said, and says what k3d said if it never answers" do
      stub(ClockMock, :sleep, fn 2_000 -> :ok end)
      refused = {"The connection to the server was refused\n", 1}
      started = {"FATA failed to read a log line\n", 1}

      mock_programs_recording(exists: true, started: started, ready: [refused, refused])
      assert {:ok, "The cluster ehos is running" <> _} = start(clock: ClockMock)

      mock_programs_recording(exists: true, started: started, ready: List.duplicate(refused, 90))

      assert start(clock: ClockMock) ==
               {:error,
                "The API server of ehos did not answer after 90 attempts. k3d said:\n" <>
                  "FATA failed to read a log line\n"}
    end

    test "installs nothing again when EHOS runs an image from elsewhere" do
      for image <- [
            "ghcr.io/empoweredhouse/ehos@#{@digest}",
            "other.io/k3d-ehos-registry.localhost:5111/ehos@#{@digest}"
          ] do
        calls =
          mock_programs_recording(
            exists: true,
            node_address: "192.168.107.2",
            slices: [["192.168.107.2"]],
            running_image: image
          )

        assert {:error, "EHOS runs an image that is not from the cluster's registry." <> _} =
                 start()

        refute Enum.any?(calls.(), &match?({"helm", ["upgrade" | _]}, &1))
      end
    end

    test "installs nothing again on a cluster that deploy refuses" do
      calls =
        mock_programs_recording(
          exists: true,
          published: [8080],
          node_address: "192.168.107.2",
          slices: [["192.168.107.2"]]
        )

      assert {:error, "The cluster ehos does not publish port 443" <> _} = start()
      refute Enum.any?(calls.(), &match?({"helm", ["upgrade" | _]}, &1))
    end

    test "says when the Service never names the node's address" do
      stub(ClockMock, :sleep, fn 2_000 -> :ok end)
      mock_programs_recording(exists: true, node_address: "192.168.107.2")

      assert start(clock: ClockMock) ==
               {:error,
                "The kubernetes Service of ehos names 192.168.107.3/32, not the node's " <>
                  "192.168.107.2/32, after 90 attempts"}

      mock_programs_recording(exists: true, node_address: "192.168.107.2", slices: [[]])

      assert start(clock: ClockMock) ==
               {:error,
                "The kubernetes Service of ehos names no address, not the node's " <>
                  "192.168.107.2/32, after 90 attempts"}
    end

    test "reads only an address from Docker, and installs nothing when the policies admit any" do
      calls =
        mock_programs_recording(
          exists: true,
          node_address: "WARNING: a config file 192.168.107.2",
          slices: [["192.168.107.2"]],
          pinned: "0.0.0.0/0"
        )

      assert start() == {:ok, "The cluster ehos is running. EHOS is at https://ehos.localhost"}
      refute Enum.any?(calls.(), &match?({"helm", ["upgrade" | _]}, &1))
    end

    test "starts nothing when there is no cluster" do
      calls = mock_programs_recording(exists: false)

      assert start() == {:error, "There is no cluster ehos. Run `mix ehos.cluster up`"}
      refute Enum.any?(calls.(), &match?({"k3d", ["cluster", "start" | _]}, &1))
    end
  end

  defp start(opts \\ []) do
    Cluster.start(
      Keyword.merge(
        [
          runner: CommandRunnerMock,
          config_file: config_file(),
          loopback: LoopbackMock,
          ca_file: ca_file(),
          values_file: values_file(),
          outside_database_dir: outside_dir()
        ],
        opts
      )
    )
  end

  defp deploy(opts \\ []) do
    Cluster.deploy(
      Keyword.merge(
        [
          runner: CommandRunnerMock,
          config_file: config_file(),
          ca_file: ca_file(),
          values_file: values_file(),
          outside_database_dir: outside_dir()
        ],
        opts
      )
    )
  end

  defp up(opts \\ []) do
    Cluster.up(
      Keyword.merge(
        [
          runner: CommandRunnerMock,
          config_file: config_file(),
          loopback: LoopbackMock,
          ca_file: ca_file(),
          values_file: values_file(),
          outside_database_dir: outside_dir()
        ],
        opts
      )
    )
  end

  # Stubs every program with success and returns a function listing the calls made, in order.
  #
  #   * `:exists` — whether `k3d cluster get` finds the cluster, until `k3d cluster create` runs;
  #   * `:fail` — `{program, first argument}` of a call that fails with "boom";
  #   * `:create` — what `k3d cluster create` answers first, one answer a call, before it succeeds;
  #   * `:push_output` — what `docker push` prints (by default, a digest);
  #   * `:ca_output` — what `kubectl get secret` prints for the CA (by default, a certificate);
  #   * `:published` — the host ports the cluster's load balancer publishes (by default, 443);
  #   * `:gh` — what `gh auth token` returns (by default, a token);
  #   * `:definition` — the number of the definition the cluster was made with (by default, 1).
  defp mock_programs_recording(opts) do
    creates = Keyword.get(opts, :create, [])

    {:ok, agent} =
      Agent.start_link(fn -> %{calls: [], exists: opts[:exists], creates: creates} end)

    fail = Keyword.get(opts, :fail)
    push_output = Keyword.get(opts, :push_output, "dev: digest: #{@digest} size: 856\n")
    ca_output = Keyword.get(opts, :ca_output, Base.encode64(@ca_pem))
    pull? = Keyword.get(opts, :pull_credential, false)
    published = Keyword.get(opts, :published, [443])
    # D-117: a cluster created before EHOS installed its own Traefik runs k3s's.
    Process.put({__MODULE__, :bundled_traefik}, Keyword.get(opts, :bundled_traefik, false))
    # D-170: whether the stand-in for a database outside the installation runs.
    Process.put({__MODULE__, :outside_running}, Keyword.get(opts, :outside_running, false))
    # #1976: the chart's version the NATS server's claim template carries, "" when none.
    Process.put({__MODULE__, :nats_version}, Keyword.get(opts, :nats_version, ""))
    # #2551: what `start` reads: the API server's answers to /readyz, one a call, then success;
    # its address now; the address the chart's policies name; the image governance runs.
    Process.put({__MODULE__, :ready}, Keyword.get(opts, :ready, []))

    # The addresses the `kubernetes` Service names, one list a call until the last.
    Process.put({__MODULE__, :slices}, Keyword.get(opts, :slices, [["192.168.107.3"]]))

    Process.put({__MODULE__, :start}, %{
      started: Keyword.get(opts, :started, {"", 0}),
      node_address: Keyword.get(opts, :node_address, "192.168.107.3"),
      pinned: Keyword.get(opts, :pinned, "192.168.107.3/32"),
      running_image:
        Keyword.get(opts, :running_image, "k3d-ehos-registry.localhost:5111/ehos@#{@digest}")
    })

    # D-268: the number of the definition the cluster was made with, as its server's label says.
    definition = Keyword.get(opts, :definition, "1")

    # Commands answered the same whatever came before.
    fixed = %{
      {"docker",
       [
         "inspect",
         "--format",
         ~s({{index .Config.Labels "io.empoweredhouse.ehos.definition"}}),
         "k3d-ehos-server-0"
       ]} => {definition <> "\n", 0},
      # Whether each of the cluster's containers runs, after a start k3d said failed.
      {"docker",
       [
         "inspect",
         "--format",
         "{{.State.Running}}",
         "k3d-ehos-server-0",
         "k3d-ehos-serverlb",
         "k3d-ehos-registry.localhost"
       ]} => {"true\ntrue\ntrue\n", 0},
      # The context ehos_platform looks for in the default kubeconfig, which k3d wrote.
      {"kubectl", ["config", "get-contexts", "--output=name"]} => {"k3d-other\nk3d-ehos\n", 0},
      {"gh", ["auth", "token"]} => Keyword.get(opts, :gh, {"gho_from_gh\n", 0}),
      {"git", ["rev-parse", "HEAD"]} => Keyword.get(opts, :head, {"#{@commit}\n", 0}),
      {"git", ["status", "--porcelain", "--untracked-files=all"]} =>
        Keyword.get(opts, :git_status, {"", 0}),
      # D-148: the k3s release the cluster's node runs.
      {"kubectl",
       [
         "--context",
         "k3d-ehos",
         "get",
         "nodes",
         "--output",
         "jsonpath={.items[*].status.nodeInfo.kubeletVersion}"
       ]} => {Keyword.get(opts, :k3s_running, "v1.37.1+k3s1"), 0}
    }

    answer = fn program, args ->
      state = Agent.get_and_update(agent, &{&1, %{&1 | calls: [{program, args} | &1.calls]}})

      cond do
        fail == {program, hd(args)} ->
          {"boom\n", 1}

        match?({"k3d", ["cluster", "create" | _]}, {program, args}) ->
          create(agent)

        match?({"kubectl", [_, _, "get", "secret", "ehos-pull-credential" | _]}, {program, args}) ->
          pull_credential(pull?, args)

        match?({"kubectl", [_, _, "get", "secret" | _]}, {program, args}) ->
          {ca_output, 0}

        match?({"k3d", ["cluster", "get", _, "--output", "json"]}, {program, args}) ->
          {k3d_description(published), 0}

        Map.has_key?(fixed, {program, args}) ->
          fixed[{program, args}]

        match?({"docker", ["build" | _]}, {program, args}) ->
          {"", 0}

        true ->
          other_answer(program, args, state.exists, push_output, opts)
      end
    end

    stub(CommandRunnerMock, :run, answer)
    # From ehos_platform 0.30.0 on, `EhosPlatform.Install` reads releases through Helm, and pulls
    # charts, with a bound (ehos-tools#1850).
    stub(CommandRunnerMock, :run_bounded, fn program, args, _timeout -> answer.(program, args) end)

    fn -> agent |> Agent.get(& &1.calls) |> Enum.reverse() end
  end

  defp other_answer(program, args, exists?, push_output, opts) do
    start_answer(program, args, exists?) ||
      answer(program, args, exists?, push_output, Keyword.get(opts, :installed, false))
  end

  # What `start` asks that nothing else does, or `nil`.
  defp start_answer("k3d", ["cluster", "list", "--output", "json"], exists?),
    do: {Jason.encode!(if exists?, do: [%{"name" => "ehos"}], else: []), 0}

  defp start_answer("k3d", ["cluster", "start", "ehos"], _exists?),
    do: Process.get({__MODULE__, :start}).started

  defp start_answer("kubectl", [_, _, "--request-timeout=5s", "get", "--raw", "/readyz"], _),
    do: ready()

  defp start_answer("docker", ["inspect", "--format", _format, "k3d-ehos-server-0"], _exists?),
    do: {Process.get({__MODULE__, :start}).node_address <> " \n", 0}

  defp start_answer(
         "kubectl",
         [_, _, "--request-timeout=5s", "-n", "default", "get", "endpointslice" | _],
         _
       ) do
    {Jason.encode!(%{
       "endpoints" => [%{"addresses" => next_slice()}],
       "ports" => [%{"port" => 6443}]
     }), 0}
  end

  # kubectl's warnings come before its JSON, in the same output.
  defp start_answer("kubectl", [_, _, "--request-timeout=5s", "get", "networkpolicy" | _], _) do
    policies = %{"items" => [api_policy(Process.get({__MODULE__, :start}).pinned)]}
    {"Warning: a resource list could not be read\n" <> Jason.encode!(policies), 0}
  end

  defp start_answer("kubectl", [_, _, "-n", _, "get", "deployment", "ehos-governance" | _], _),
    do: {Process.get({__MODULE__, :start}).running_image, 0}

  defp start_answer(_program, _args, _exists?), do: nil

  # The next of the `:slices`, the last one for every call after it.
  defp next_slice do
    case Process.get({__MODULE__, :slices}) do
      [last] ->
        last

      [next | rest] ->
        Process.put({__MODULE__, :slices}, rest)
        next
    end
  end

  # The next of the `:ready` answers to /readyz, then success.
  defp ready do
    case Process.get({__MODULE__, :ready}) do
      [answer | rest] ->
        Process.put({__MODULE__, :ready}, rest)
        answer

      [] ->
        {"ok", 0}
    end
  end

  # A policy of the chart that lets its pods reach the API server at `cidr`, and DNS anywhere.
  defp api_policy(cidr) do
    %{
      "metadata" => %{"name" => "ehos-data-to-dns-and-api", "namespace" => "ehos-data"},
      "spec" => %{
        "egress" => [
          %{"to" => [%{"ipBlock" => %{"cidr" => "0.0.0.0/0"}}], "ports" => [%{"port" => 53}]},
          %{"to" => [%{"ipBlock" => %{"cidr" => cidr}}], "ports" => [%{"port" => 6443}]}
        ]
      }
    }
  end

  # What `k3d cluster create` answers: the next of the `:create` answers, then success, after
  # which the cluster exists.
  defp create(agent) do
    Agent.get_and_update(agent, fn
      %{creates: [answer | rest]} = state -> {answer, %{state | creates: rest}}
      state -> {{"", 0}, %{state | exists: true}}
    end)
  end

  defp progress_to(test), do: &send(test, {:progress, &1})

  # The `--build-arg`s of the one `docker build` among `calls`.
  defp build_args(calls) do
    [args] = for {"docker", ["build" | args]} <- calls, do: args

    args
    |> Enum.chunk_every(2, 1, :discard)
    |> Enum.flat_map(fn
      ["--build-arg", arg] -> [arg]
      _other -> []
    end)
  end

  # D-171: the credential `up --from-release` wrote, which ehos_platform reads as JSON to copy it
  # into ehos-data; then whether ehos-system holds the one a developer made, as kubectl answers.
  defp pull_credential(_pull?, [
         _,
         _,
         "get",
         "secret",
         _,
         "-n",
         "ehos-system",
         "--ignore-not-found" | _
       ]) do
    config = Base.encode64(~s({"auths":{"ghcr.io":{"auth":"b2N0b2NhdDp0b2tlbg=="}}}))
    {JSON.encode!(%{"data" => %{".dockerconfigjson" => config}}), 0}
  end

  defp pull_credential(pull?, _args), do: pull_credential(pull?)

  # Whether ehos-system holds the pull credential a developer made, as kubectl answers.
  defp pull_credential(true), do: {"secret/ehos-pull-credential\n", 0}

  defp pull_credential(false),
    do: {~s|Error from server (NotFound): secrets "ehos-pull-credential" not found\n|, 1}

  defp pull_credential(:unreachable),
    do: {"The connection to the server 0.0.0.0:6550 was refused\n", 1}

  # Whether EHOS is installed, as `up --from-release` asks before it installs a release.
  defp answer("kubectl", [_, _, "-n", _, "get", "deployment/ehos-governance"], _, _, true),
    do: {"deployment.apps/ehos-governance\n", 0}

  defp answer("kubectl", [_, _, "-n", _, "get", "deployment/ehos-governance"], _, _, false),
    do: {~s|Error from server (NotFound): deployments "ehos-governance" not found\n|, 1}

  defp answer(
         "kubectl",
         [_, _, "-n", _, "get", "deployment/ehos-governance"],
         _,
         _,
         :unreachable
       ),
       do: {"The connection to the server 0.0.0.0:6550 was refused\n", 1}

  # A release's chart, pulled into the directory named, as `helm pull` saves it.
  defp answer("helm", ["pull", _reference, "--destination", dir | _], _, _, _) do
    File.write!(Path.join(dir, "ehos-0.17.0.tgz"), "")
    {"Pulled\n", 0}
  end

  # ehos_platform 0.11.0 (ehos-tools#429): Traefik is denied the cluster's Secrets, as
  # `kubectl auth can-i` says with a `no` and exit 1.
  defp answer("kubectl", [_, _, "auth", "can-i" | _], _, _, _), do: {"no\n", 1}

  defp answer("k3d", ["cluster", "get" | _], exists?, _push, _installed?),
    do: if(exists?, do: {"", 0}, else: {"not found", 1})

  defp answer("docker", ["push" | _], _exists?, push_output, _installed?), do: {push_output, 0}

  defp answer("helm", ["package" | _], _exists?, _push, _installed?),
    do: {"Successfully packaged chart and saved it to: /tmp/x/ehos-0.1.0.tgz\n", 0}

  defp answer("kubectl", [_, _, "get", "crd", "helmcharts.helm.cattle.io" | _], _, _, _) do
    if Process.get({__MODULE__, :bundled_traefik}),
      do: {"customresourcedefinition.apiextensions.k8s.io/helmcharts.helm.cattle.io\n", 0},
      else: {"", 0}
  end

  defp answer("kubectl", [_, _, "get", "helmchart" | _], _, _, _),
    do: {"traefik traefik-crd", 0}

  # Traefik's chart, unpacked with one of its CRDs.
  defp answer("helm", ["pull", _reference, "--untar", "--untardir", dir | _], _, _, _) do
    crds = Path.join(dir, "traefik/crds")
    File.mkdir_p!(crds)

    File.write!(
      Path.join(crds, "traefik.io_ingressroutetcps.yaml"),
      "kind: CustomResourceDefinition\n"
    )

    {"Pulled: ghcr.io/traefik/helm/traefik\n", 0}
  end

  defp answer("docker", ["inspect", "--type", "container" | _], _, _, _) do
    if Process.get({__MODULE__, :outside_running}),
      do: {"true\n", 0},
      else: {"Error: No such object: ehos-outside-database\n", 1}
  end

  defp answer("kubectl", [_, _, "-n", _, "get", "statefulset", "ehos-nats" | _], _, _, _),
    do: {Process.get({__MODULE__, :nats_version}), 0}

  # No release of a prerequisite is there yet. From ehos_platform 0.30.0 on, an answer of Helm
  # that is not JSON is an error, not a release that is not installed (ehos-tools#1850).
  defp answer("helm", ["list" | _], _, _, _), do: {"[]\n", 0}

  defp answer(_program, _args, _exists?, _push, _installed?), do: {"", 0}

  # What `k3d cluster get --output json` prints, trimmed to what is read, after a line on stderr.
  defp k3d_description(published) do
    mappings = Map.new(published, &{"#{&1}/tcp", [%{"HostIp" => "", "HostPort" => "#{&1}"}]})

    "INFO[0000] a line k3d logs on stderr\n" <>
      Jason.encode!([
        %{
          "name" => "ehos",
          "nodes" => [
            %{"name" => "k3d-ehos-server-0", "role" => "server", "portMappings" => nil},
            %{"name" => "k3d-ehos-serverlb", "role" => "loadbalancer", "portMappings" => mappings}
          ]
        }
      ])
  end

  defp context_of(args), do: value_of(args, "--kube-context")

  defp value_of(args, flag) do
    args |> Enum.drop_while(&(&1 != flag)) |> Enum.at(1)
  end

  # Where this test's deploys write the CA's certificate, unless it names another.
  defp ca_file, do: Process.get({__MODULE__, :ca_file})
  defp config_file, do: Process.get({__MODULE__, :config_file})

  # Where this test's deploys write the chart values for `shared`.
  defp values_file, do: Process.get({__MODULE__, :values_file})
  defp outside_dir, do: Process.get({__MODULE__, :outside_dir})

  # What `up` and `deploy` say once the build runs, its certificate's CA written to `ca_file`.
  defp running(ca_file) do
    {:ok,
     "EHOS is running at https://ehos.localhost (image #{@digest}). Its certificate is signed " <>
       "by the cluster's CA, in #{ca_file}"}
  end

  defp mock_k3d_describing(description) do
    stub(CommandRunnerMock, :run, fn
      "k3d", ["cluster", "get", _name, "--output", "json"] -> {description, 0}
      "k3d", ["cluster", "list", "--output", "json"] -> {~s([{"name": "ehos"}]), 0}
      "k3d", _args -> {"", 0}
    end)
  end

  defp mock_kubectl(answer), do: stub(CommandRunnerMock, :run, fn "kubectl", _args -> answer end)

  # The cluster answers, and every other program is missing.
  defp mock_programs_without_docker do
    stub(CommandRunnerMock, :run, fn
      "k3d", ["cluster", "get", _name, "--output", "json"] -> {k3d_description([443]), 0}
      "k3d", ["cluster", "list", "--output", "json"] -> {~s([{"name": "ehos"}]), 0}
      "k3d", _args -> {"", 0}
      "kubectl", [_, _, "get", "nodes" | _] -> {"v1.37.1+k3s1", 0}
      "kubectl", _args -> {"", 0}
      _program, _args -> {:error, :not_found}
    end)
  end

  defp mock_cluster_list(output, status \\ 0) do
    expect(CommandRunnerMock, :run, fn "k3d", ["cluster", "list", "--output", "json"] ->
      {output, status}
    end)
  end

  # ehos_platform asks k3d again whether the cluster is there before it deletes it (D-268).
  defp mock_cluster_delete do
    expect(CommandRunnerMock, :run, fn "docker", ["rm", "-f", "-v", "ehos-outside-database"] ->
      {"Error response from daemon: No such container: ehos-outside-database\n", 1}
    end)

    mock_cluster_list(~s([{"name":"ehos"}]))

    config = config_file()

    expect(CommandRunnerMock, :run, fn "k3d", ["cluster", "delete", "--config", ^config] ->
      {"", 0}
    end)
  end

  defp mock_k3d_missing,
    do: expect(CommandRunnerMock, :run, fn "k3d", _args -> {:error, :not_found} end)

  defp mock_pods(output) do
    expect(CommandRunnerMock, :run, fn "kubectl",
                                       [
                                         "--context",
                                         "k3d-ehos",
                                         "get",
                                         "pods",
                                         "-n",
                                         "ehos-system"
                                       ] ->
      {output, 0}
    end)
  end

  # GitHub's API, as Ehos.Dev.ReleaseTest has it: the newest release and its release.json.
  defp mock_latest_release(version \\ "0.17.0") do
    test = self()

    Req.Test.stub(__MODULE__, fn conn ->
      send(test, {:github, conn.request_path, Plug.Conn.get_req_header(conn, "authorization")})

      case conn.request_path do
        "/repos/EmpoweredHouse/eh-os/releases/latest" ->
          Req.Test.json(conn, %{
            "tag_name" => "v" <> version,
            "assets" => [
              %{
                "name" => "release.json",
                "url" => "https://api.github.com/repos/EmpoweredHouse/eh-os/releases/assets/7"
              }
            ]
          })

        "/repos/EmpoweredHouse/eh-os/releases/assets/7" ->
          Req.Test.json(conn, %{
            "schema" => "ehos.release/v1",
            "component" => "ehos",
            "version" => version,
            "image" => @release_image,
            "chart" => @release_chart
          })
      end
    end)
  end

  defp from_release(opts \\ []) do
    env = Keyword.get(opts, :env, %{"GHCR_USERNAME" => "octocat", "GHCR_TOKEN" => "ghs_job"})

    up(
      from_release: "newest",
      env: &Map.get(env, &1),
      req_options: [plug: {Req.Test, __MODULE__}]
    )
  end
end
