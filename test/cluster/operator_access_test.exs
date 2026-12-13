defmodule Ehos.Cluster.OperatorAccessTest do
  # D-55: the operator's power is bounded by the API server, for reads and for writes. Each request
  # is made as its service account, with --dry-run=server, so the API server authorizes and admits
  # it in full and nothing is written. Each refusal names the layer that refuses it: RBAC
  # (`:forbidden`) or the chart's admission policy (`{:denied, policy}`).
  use Ehos.ClusterCase, async: true

  @moduletag :tmp_dir
  @moduletag evidence: "D-55"

  @writes "ehos-operator-writes"
  @addresses "ehos-addresses"
  @images "ehos-environment-images"
  @priority "ehos-environment-priority"

  setup_all do
    dir =
      Path.join(System.tmp_dir!(), "ehos-operator-access-#{System.unique_integer([:positive])}")

    File.mkdir_p!(dir)

    name = "cluster-test-#{System.unique_integer([:positive])}"
    managed = "ehos-env-#{name}"
    unlabelled = "cluster-test-plain-#{System.unique_integer([:positive])}"

    kubectl!(["-n", namespace(), "apply", "-f", write!(environment(name), dir)])
    kubectl!(["create", "namespace", unlabelled])

    on_exit(fn ->
      kubectl(["-n", namespace(), "delete", "ehosenvironment", name, "--wait=false"])
      kubectl(["delete", "namespace", unlabelled, "--wait=false"])
      File.rm_rf!(dir)
    end)

    await_operator_rights(managed)

    %{name: name, managed: managed, unlabelled: unlabelled, operator: service_account("operator")}
  end

  describe "reading Secrets" do
    test "is refused in ehos-system, and allowed in a namespace it made", %{
      operator: operator,
      managed: managed
    } do
      refute can_i?(operator, "get", "secrets", namespace())
      refute can_i?(operator, "list", "secrets", namespace())
      refute can_i?(operator, "get", "secrets", "default")
      refute can_i?(operator, "get", "configmaps", namespace())

      assert can_i?(operator, "get", "secrets", managed)
    end

    # D-206 (#1931): in ehos-system, NATS's keys and the server's configuration, and the NATS CA's
    # copy, each by its name; not the server's own Secret, which holds its key, nor the keys that
    # sign credentials.
    test "in ehos-system, only NATS's two Secrets and the CA's copy", %{operator: operator} do
      for name <- ["ehos-nats-keys", "ehos-nats-config"] do
        assert can_i?(operator, "get", "secrets/#{name}", namespace()), name
      end

      assert can_i?(operator, "get", "configmaps/ehos-nats-ca", namespace())
      refute can_i?(operator, "get", "secrets/ehos-nats-tls", namespace())
      refute can_i?(operator, "get", "secrets/ehos-governance-signing-keys", namespace())
    end

    # It restarts the NATS server after its keys change, and no other pod of ehos-system.
    test "in ehos-system, it deletes only the NATS server's pods", %{operator: operator} do
      assert can_i?(operator, "delete", "pods/ehos-nats-0", namespace())
      refute can_i?(operator, "delete", "pods/ehos-governance-0", namespace())
      refute can_i?(operator, "delete", "pods", namespace())
    end

    # RBAC cannot name what is created: admission holds it to NATS's two names, as Opaque Secrets.
    # A token Secret of either name would have the cluster write an account's token into it.
    test "in ehos-system, it creates no Secret but NATS's two, and no token", %{
      operator: operator,
      tmp_dir: dir
    } do
      other = %{
        "apiVersion" => "v1",
        "kind" => "Secret",
        "metadata" => %{"name" => "ehos-nats-other"}
      }

      token = %{
        "apiVersion" => "v1",
        "kind" => "Secret",
        "type" => "kubernetes.io/service-account-token",
        "metadata" => %{
          "name" => "ehos-nats-config",
          "annotations" => %{"kubernetes.io/service-account.name" => "ehos-governance"}
        }
      }

      assert create_as(operator, namespace(), other, dir) == {:denied, @writes}
      assert create_as(operator, namespace(), token, dir) == {:denied, @writes}
    end
  end

  describe "writing where it did not make the namespace" do
    test "is refused in default and in a namespace without its label", %{
      operator: operator,
      unlabelled: unlabelled,
      tmp_dir: dir
    } do
      for ns <- ["default", unlabelled] do
        # RoleBindings it may create anywhere, so only the policy stands between.
        assert create_as(operator, ns, role_binding(), dir) == {:denied, @writes}
        # A ConfigMap it may write only where it bound its namespace role.
        assert {:forbidden, _} = create_as(operator, ns, config_map(), dir)
      end
    end

    # Its ClusterRole lets it create RoleBindings everywhere: in its own namespace, a binding of its
    # namespace role would give it the Secrets there, the signing keys among them.
    test "is refused, in its own namespace, for anything but its objects, lease and events", %{
      operator: operator,
      tmp_dir: dir
    } do
      assert create_as(operator, namespace(), role_binding(), dir) == {:denied, @writes}

      assert as(operator, [
               "-n",
               namespace(),
               "delete",
               "rolebinding",
               "ehos-governance",
               "--dry-run=server"
             ]) == {:denied, @writes}
    end

    # CloudNativePG's lease in ehos-system elects the governance database's primary.
    test "is refused on any lease but its own", %{operator: operator} do
      patch = fn lease ->
        as(operator, [
          "-n",
          namespace(),
          "patch",
          "lease",
          lease,
          "--type",
          "merge",
          "-p",
          ~s({"spec":{"holderIdentity":"someone-else"}}),
          "--dry-run=server"
        ])
      end

      own =
        kubectl!(["-n", namespace(), "get", "leases", "-o", "name"])
        |> String.split("\n", trim: true)
        |> Enum.map(&String.replace_prefix(&1, "lease.coordination.k8s.io/", ""))
        |> Enum.find(&String.starts_with?(&1, "ehos-system-ehos-operator-"))

      assert own, "the operator holds no lease"
      assert {:forbidden, _} = patch.("ehos-governance-db")
      assert patch.(own) == :allowed
    end

    test "is allowed in a namespace it made", %{
      operator: operator,
      managed: managed,
      tmp_dir: dir
    } do
      assert create_as(operator, managed, config_map(), dir) == :allowed
      assert create_as(operator, managed, role_binding(), dir) == :allowed
    end
  end

  describe "namespaces" do
    test "it may not label kube-system, nor change a namespace it made", %{
      operator: operator,
      managed: managed
    } do
      for ns <- ["kube-system", managed] do
        assert {:forbidden, _} =
                 as(operator, [
                   "label",
                   "namespace",
                   ns,
                   "app.kubernetes.io/managed-by=ehos-operator",
                   "pod-security.kubernetes.io/enforce=privileged",
                   "--overwrite",
                   "--dry-run=server"
                 ])
      end
    end

    test "it creates only an environment's namespace, with every Pod Security label restricted",
         %{operator: operator, tmp_dir: dir} do
      assert create_as(operator, "default", namespace_manifest("probe", %{}), dir) == :allowed

      production = %{"ehos.empowered.house/environment-type" => "production"}

      assert create_as(operator, "default", namespace_manifest("probe", production), dir) ==
               :allowed

      for labels <- [
            %{"pod-security.kubernetes.io/enforce" => "privileged"},
            %{"pod-security.kubernetes.io/enforce-version" => "v1.24"},
            %{"app.kubernetes.io/managed-by" => "Helm"},
            %{"ehos.empowered.house/environment" => "another"},
            %{"ehos.empowered.house/environment-type" => "temporary"},
            %{"trusted-by-some-policy" => "yes"}
          ] do
        assert create_as(operator, "default", namespace_manifest("probe", labels), dir) ==
                 {:denied, @writes},
               "a namespace labelled #{inspect(labels)} was allowed"
      end
    end

    # #64: where PodNodeSelector or PodTolerationRestriction run, an annotation would place an
    # environment's pods on nodes it should not reach.
    test "it creates a namespace with no annotation", %{operator: operator, tmp_dir: dir} do
      annotated =
        put_in(namespace_manifest("probe", %{}), ["metadata", "annotations"], %{
          "scheduler.alpha.kubernetes.io/node-selector" =>
            "node-role.kubernetes.io/control-plane="
        })

      assert create_as(operator, "default", annotated, dir) == {:denied, @writes}
    end

    test "it deletes only a namespace it made", %{operator: operator, unlabelled: unlabelled} do
      assert as(operator, ["delete", "namespace", unlabelled, "--dry-run=server"]) ==
               {:denied, @writes}
    end
  end

  test "it binds only its namespace role, and only to itself", %{
    operator: operator,
    managed: managed,
    tmp_dir: dir
  } do
    to_another_account =
      put_in(role_binding(), ["subjects"], [
        %{"kind" => "ServiceAccount", "name" => "default", "namespace" => managed}
      ])

    assert create_as(operator, managed, to_another_account, dir) == {:denied, @writes}

    # To another role, RBAC's escalation check refuses first: it has `bind` on its namespace role
    # alone, and holds none of what `admin` grants.
    to_another_role = put_in(role_binding(), ["roleRef", "name"], "admin")
    assert {:error, output} = create_as(operator, managed, to_another_role, dir)
    assert output =~ "is attempting to grant RBAC permissions not currently held"
  end

  # D-117, #828: an address is written only in ehos-addresses, its host from its labels.
  test "an Ingress is written only in ehos-addresses, naming <its host label>.<its environment>.<the installation's host>",
       %{operator: operator, managed: managed, name: name, tmp_dir: dir} do
    assert create_as(operator, @addresses, ingress("ledger", name), dir) == :allowed
    assert create_as(operator, managed, ingress("ledger", name), dir) == {:denied, @writes}

    for {change, why} <- [
          {&put_host(&1, "ehos.localhost"), "the console's host"},
          {&put_host(&1, "other.#{name}.ehos.localhost"), "another host label's"},
          {&put_host(&1, "ledger.staging.ehos.localhost"), "another environment's"},
          {&put_label(&1, "ehos.empowered.house/host", "ledger.x"), "a host label with a dot"},
          {&put_label(&1, "ehos.empowered.house/environment", "staging.ehos"),
           "an environment label with a dot"}
        ] do
      assert create_as(operator, @addresses, change.(ingress("ledger", name)), dir) ==
               {:denied, @writes},
             why
    end
  end

  # Two passes that both found ledger-api free cannot hand ledger-api's Service to ledger.
  test "a Service it made stays the application's it was made for", %{
    operator: operator,
    managed: managed,
    tmp_dir: dir
  } do
    service = fn application ->
      %{
        "apiVersion" => "v1",
        "kind" => "Service",
        "metadata" => %{
          "name" => "cluster-test-owned",
          "labels" => %{
            "app.kubernetes.io/managed-by" => "ehos-operator",
            "ehos.empowered.house/application" => application
          }
        },
        "spec" => %{"ports" => [%{"port" => 4000}]}
      }
    end

    kubectl!([
      "--as",
      operator,
      "-n",
      managed,
      "create",
      "-f",
      write!(service.("ledger-api"), dir)
    ])

    on_exit(fn ->
      kubectl(["-n", managed, "delete", "service", "cluster-test-owned", "--wait=false"])
    end)

    path = write!(service.("ledger"), dir)
    apply = ["apply", "--server-side", "--force-conflicts", "--dry-run=server", "-f", path]

    assert as(operator, ["-n", managed | apply]) == {:denied, @writes}
  end

  # D-62, #64: `mix ehos.cluster deploy` gives every application's Ingress the local CA's issuer,
  # and the chart Traefik's TLS entrypoint alone and HSTS (#578); D-117: its class as Traefik's
  # annotation.
  test "an Ingress carries the installation's class and annotations, and sends to its own Service",
       %{operator: operator, name: name, tmp_dir: dir} do
    ingress = ingress("ledger", name)

    # So each change below is refused for itself, not for an Ingress the policy refuses anyway.
    assert create_as(operator, @addresses, ingress, dir) == :allowed

    for {change, why} <- [
          {&put_in(&1, ["spec", "ingressClassName"], "traefik"), "a class in its spec"},
          {&update_in(&1, ["metadata", "annotations"], fn annotations ->
             Map.delete(annotations, "kubernetes.io/ingress.class")
           end), "no class"},
          {&put_in(&1, ["metadata", "annotations"], %{}), "no annotation"},
          {&put_in(
             &1,
             ["metadata", "annotations", "traefik.ingress.kubernetes.io/router.priority"],
             "1000"
           ), "one more annotation"},
          {&put_in(
             &1,
             ["metadata", "annotations", "traefik.ingress.kubernetes.io/router.middlewares"],
             "kube-system-strip@kubernetescrd"
           ), "another middleware, without HSTS"},
          {&put_in(
             &1,
             ["metadata", "annotations", "traefik.ingress.kubernetes.io/router.entrypoints"],
             "web,websecure"
           ), "served on port 80 too"},
          {&put_in(
             &1,
             ["metadata", "annotations", "cert-manager.io/cluster-issuer"],
             "ehos-data"
           ), "another issuer"},
          {&update_in(&1, ["spec", "rules"], fn [rule] ->
             [put_in(rule, ["http", "paths"], [backend("ehos-governance")])]
           end), "another Service"},
          {&update_in(&1, ["spec", "tls"], fn [tls] ->
             [Map.put(tls, "secretName", "ehos-tls-another")]
           end), "another certificate"}
        ] do
      assert create_as(operator, @addresses, change.(ingress), dir) == {:denied, @writes}, why
    end
  end

  # D-117: an external name for the entry's own Service, which Traefik follows; anything else it
  # named, the governance plane or the cloud's metadata address, Traefik would send the internet to.
  test "an address's Service names only the entry's own Service in its environment", %{
    operator: operator,
    managed: managed,
    name: name,
    tmp_dir: dir
  } do
    assert create_as(operator, @addresses, address_service("ledger", name), dir) == :allowed

    for {target, why} <- [
          {"ehos-governance.ehos-system.svc.cluster.local", "the governance plane"},
          {"169.254.169.254", "the cloud's metadata address"},
          {"ledger.ehos-env-staging.svc.cluster.local", "another environment's Service"},
          {"other.ehos-env-#{name}.svc.cluster.local", "another entry's Service"}
        ] do
      service = put_in(address_service("ledger", name), ["spec", "externalName"], target)
      assert create_as(operator, @addresses, service, dir) == {:denied, @writes}, why
    end

    assert create_as(operator, @addresses, service(%{}), dir) == {:denied, @writes}
    assert {:denied, _policy} = create_as(operator, managed, address_service("ledger", name), dir)
  end

  test "an address keeps the labels it was made with", %{
    operator: operator,
    name: name,
    tmp_dir: dir
  } do
    service = put_in(address_service("ledger", name), ["metadata", "name"], "cluster-test-kept")
    kubectl!(["--as", operator, "-n", @addresses, "create", "-f", write!(service, dir)])

    on_exit(fn ->
      kubectl(["-n", @addresses, "delete", "service", "cluster-test-kept", "--wait=false"])
    end)

    moved = put_label(service, "ehos.empowered.house/namespace-uid", "another")
    path = write!(moved, dir)
    apply = ["apply", "--server-side", "--force-conflicts", "--dry-run=server", "-f", path]

    assert as(operator, ["-n", @addresses | apply]) == {:denied, @writes}
  end

  test "in ehos-addresses it writes nothing but addresses", %{operator: operator, tmp_dir: dir} do
    assert {:forbidden, _} = create_as(operator, @addresses, config_map(), dir)
    assert {:forbidden, _} = create_as(operator, @addresses, secret(), dir)
    # Both policies refuse it: the operator's, and the one on who writes in ehos-addresses, which
    # the API server may ask first.
    assert {:denied, policy} = create_as(operator, @addresses, role_binding(), dir)
    assert policy in [@writes, "ehos-addresses-writers"]
    refute can_i?(operator, "get", "secrets", @addresses)
  end

  test "a Service it makes is reachable inside the installation only", %{
    operator: operator,
    managed: managed,
    tmp_dir: dir
  } do
    for spec <- [
          %{"type" => "NodePort"},
          %{"type" => "LoadBalancer"},
          %{"externalIPs" => ["203.0.113.7"]}
        ] do
      assert create_as(operator, managed, service(spec), dir) == {:denied, @writes},
             "a Service with #{inspect(spec)} was allowed"
    end

    assert create_as(operator, managed, service(%{}), dir) == :allowed
  end

  test "it changes only the finalizers of an EHOS object, never its spec", %{
    operator: operator,
    name: name
  } do
    patch = fn body ->
      as(operator, [
        "-n",
        namespace(),
        "patch",
        "ehosenvironment",
        name,
        "--type",
        "merge",
        "-p",
        Jason.encode!(body),
        "--dry-run=server"
      ])
    end

    # A change the definition takes, so that only the admission policy can refuse it: the type
    # never changes, for anyone (D-98).
    assert patch.(%{"spec" => %{"quota" => %{"pods" => "1"}}}) == {:denied, @writes}
    assert patch.(%{"metadata" => %{"labels" => %{"a" => "b"}}}) == {:denied, @writes}

    assert patch.(%{
             "metadata" => %{
               "finalizers" => ["ehos.empowered.house/environment", "example.com/other"]
             }
           }) == :allowed
  end

  describe "a pod in an environment, whoever creates it" do
    setup %{managed: managed, tmp_dir: dir} do
      image =
        kubectl!([
          "-n",
          namespace(),
          "get",
          "deployment",
          "ehos-operator",
          "-o",
          "jsonpath={.spec.template.spec.containers[0].image}"
        ])
        |> String.split("\n", trim: true)
        |> List.last()

      await_isolation_params(managed, image, dir)
      %{image: image}
    end

    test "runs an image by digest from an allowed registry", %{
      image: image,
      managed: managed,
      tmp_dir: dir
    } do
      assert {_output, 0} =
               kubectl([
                 "-n",
                 managed,
                 "create",
                 "--dry-run=server",
                 "-f",
                 write!(pod(image), dir)
               ])
    end

    test "is refused an image by tag, or from another registry, in a container or an init one",
         %{image: image, managed: managed, tmp_dir: dir} do
      [repository, digest] = String.split(image, "@")

      for bad <- [
            repository <> ":dev",
            "docker.io/library/busybox@" <> digest,
            "busybox"
          ],
          manifest <- [pod(bad), pod(image, init: bad)] do
        {output, status} =
          kubectl(["-n", managed, "create", "--dry-run=server", "-f", write!(manifest, dir)])

        assert status != 0 and output =~ "ValidatingAdmissionPolicy '#{@images}'",
               "#{bad} was not refused: #{output}"
      end
    end

    # D-143 (#1039): a workload's class or none, never EHOS's own.
    @tag evidence: "D-143"
    test "runs as a workload's PriorityClass or none, and is refused EHOS's own", %{
      image: image,
      managed: managed,
      tmp_dir: dir
    } do
      for class <- [nil, "ehos-production", "ehos-ephemeral"] do
        assert {_output, 0} =
                 kubectl([
                   "-n",
                   managed,
                   "create",
                   "--dry-run=server",
                   "-f",
                   write!(pod(image, priority: class), dir)
                 ]),
               inspect(class)
      end

      for class <- ["ehos-platform", "system-cluster-critical"] do
        {output, status} =
          kubectl([
            "-n",
            managed,
            "create",
            "--dry-run=server",
            "-f",
            write!(pod(image, priority: class), dir)
          ])

        assert status != 0 and output =~ "ValidatingAdmissionPolicy '#{@priority}'",
               "#{class} was not refused: #{output}"
      end
    end

    test "outside an environment is not the policy's", %{unlabelled: unlabelled, tmp_dir: dir} do
      assert {_output, 0} =
               kubectl([
                 "-n",
                 unlabelled,
                 "create",
                 "--dry-run=server",
                 "-f",
                 write!(pod("busybox:1.36"), dir)
               ])
    end
  end

  defp role_binding do
    %{
      "apiVersion" => "rbac.authorization.k8s.io/v1",
      "kind" => "RoleBinding",
      "metadata" => %{"name" => "probe"},
      "roleRef" => %{
        "apiGroup" => "rbac.authorization.k8s.io",
        "kind" => "ClusterRole",
        "name" => "ehos-operator-namespace"
      },
      "subjects" => [
        %{"kind" => "ServiceAccount", "name" => "ehos-operator", "namespace" => namespace()}
      ]
    }
  end

  defp service(spec) do
    %{
      "apiVersion" => "v1",
      "kind" => "Service",
      "metadata" => %{"name" => "probe"},
      "spec" => Map.merge(%{"ports" => [%{"port" => 80}], "selector" => %{"a" => "b"}}, spec)
    }
  end

  defp config_map,
    do: %{"apiVersion" => "v1", "kind" => "ConfigMap", "metadata" => %{"name" => "probe"}}

  defp namespace_manifest(environment, labels) do
    %{
      "apiVersion" => "v1",
      "kind" => "Namespace",
      "metadata" => %{
        "name" => "ehos-env-#{environment}",
        "labels" =>
          Map.merge(
            %{
              "app.kubernetes.io/managed-by" => "ehos-operator",
              "ehos.empowered.house/environment" => environment,
              # D-172: the uid of the EhosEnvironment it is made for.
              "ehos.empowered.house/environment-uid" => "e7a0c2d4-0000-4000-8000-000000000000",
              # D-174: its type, which says whether the operator deletes it on its own.
              "ehos.empowered.house/environment-type" => "ephemeral",
              "pod-security.kubernetes.io/enforce" => "restricted",
              "pod-security.kubernetes.io/audit" => "restricted",
              "pod-security.kubernetes.io/warn" => "restricted"
            },
            labels
          )
      }
    }
  end

  # An address as the operator writes it in ehos-addresses (D-117, #828), named as no address of
  # the cluster is.
  @address "cluster-test-address"

  defp address_labels(host_label, environment) do
    %{
      "app.kubernetes.io/managed-by" => "ehos-operator",
      "ehos.empowered.house/environment" => environment,
      "ehos.empowered.house/application" => "ledger",
      "ehos.empowered.house/host" => host_label,
      "ehos.empowered.house/namespace-uid" => "6c1f0e3a-0000-4000-8000-000000000000"
    }
  end

  defp ingress(host_label, environment) do
    host = "#{host_label}.#{environment}.ehos.localhost"

    %{
      "apiVersion" => "networking.k8s.io/v1",
      "kind" => "Ingress",
      "metadata" => %{
        "name" => @address,
        "labels" => address_labels(host_label, environment),
        # The installer's, and the chart's for addresses on HTTPS alone (#578), and the class.
        "annotations" => %{
          "kubernetes.io/ingress.class" => "traefik",
          "cert-manager.io/cluster-issuer" => "ehos-local-ca",
          "traefik.ingress.kubernetes.io/router.entrypoints" => "websecure",
          "traefik.ingress.kubernetes.io/router.middlewares" =>
            "ehos-ingress-ehos-application-hsts@kubernetescrd",
          "traefik.ingress.kubernetes.io/router.tls" => "true"
        }
      },
      "spec" => %{
        "rules" => [%{"host" => host, "http" => %{"paths" => [backend(@address)]}}],
        "tls" => [%{"hosts" => [host], "secretName" => "ehos-tls-" <> @address}]
      }
    }
  end

  defp put_host(ingress, host) do
    ingress
    |> update_in(["spec", "rules"], fn [rule] -> [Map.put(rule, "host", host)] end)
    |> update_in(["spec", "tls"], fn [tls] -> [Map.put(tls, "hosts", [host])] end)
  end

  defp put_label(object, label, value), do: put_in(object, ["metadata", "labels", label], value)

  defp address_service(host_label, environment) do
    %{
      "apiVersion" => "v1",
      "kind" => "Service",
      "metadata" => %{"name" => @address, "labels" => address_labels(host_label, environment)},
      "spec" => %{
        "type" => "ExternalName",
        "externalName" => "#{host_label}.ehos-env-#{environment}.svc.cluster.local",
        "ports" => [%{"name" => "web", "port" => 4000}]
      }
    }
  end

  defp secret,
    do: %{"apiVersion" => "v1", "kind" => "Secret", "metadata" => %{"name" => "probe"}}

  defp backend(service) do
    %{
      "path" => "/",
      "pathType" => "Prefix",
      "backend" => %{"service" => %{"name" => service, "port" => %{"number" => 80}}}
    }
  end

  # #2417 (after #923, #954): the policy ehos-environment-isolated takes its params from the
  # namespace's NetworkPolicy ehos-default-deny, and refuses every pod with "no params found" until
  # the operator has made it and the API server's cache holds it. Waits for each in turn; every
  # question is bounded, and the last answer is said when the wait gives up.
  defp await_isolation_params(managed, image, dir) do
    await("#{managed}'s ehos-default-deny was not made", 60, fn ->
      match?(
        {_, 0},
        kubectl([
          "-n",
          managed,
          "get",
          "networkpolicy",
          "ehos-default-deny",
          "--request-timeout=5s"
        ])
      )
    end)

    await_params(managed, write!(pod(image), dir), System.monotonic_time(:second) + 90)
  end

  defp await_params(managed, manifest, deadline) do
    {output, _status} =
      kubectl([
        "-n",
        managed,
        "create",
        "--dry-run=server",
        "--request-timeout=5s",
        "-f",
        manifest
      ])

    params_found(output =~ "no params found", output, managed, manifest, deadline)
  end

  defp params_found(false, _output, _managed, _manifest, _deadline), do: :ok

  defp params_found(true, output, managed, manifest, deadline) do
    if System.monotonic_time(:second) > deadline,
      do:
        flunk(
          "ehos-environment-isolated still found no params in #{managed} after 90 s: #{output}"
        )

    Process.sleep(1_000)
    await_params(managed, manifest, deadline)
  end

  # A pod Pod Security `restricted` admits, so only the image decides.
  defp pod(image, opts \\ []) do
    container = fn name, image ->
      %{
        "name" => name,
        "image" => image,
        "securityContext" => %{
          "allowPrivilegeEscalation" => false,
          "capabilities" => %{"drop" => ["ALL"]}
        }
      }
    end

    spec = %{
      "securityContext" => %{
        "runAsNonRoot" => true,
        "runAsUser" => 65_534,
        "seccompProfile" => %{"type" => "RuntimeDefault"}
      },
      "containers" => [container.("main", image)]
    }

    spec =
      case opts[:init] do
        nil -> spec
        init -> Map.put(spec, "initContainers", [container.("init", init)])
      end

    spec =
      case opts[:priority] do
        nil -> spec
        class -> Map.put(spec, "priorityClassName", class)
      end

    %{"apiVersion" => "v1", "kind" => "Pod", "metadata" => %{"name" => "probe"}, "spec" => spec}
  end
end
