defmodule Ehos.Cluster.AddressesAccessTest do
  # D-117, #828: who writes in ehos-addresses, which holds every environment's addresses and their
  # certificates, and in ehos-ingress, where Traefik runs, is held by the chart's admission policy,
  # not by RBAC alone: cert-manager and CloudNativePG's operator may write Services, Ingresses, pods
  # and RoleBindings anywhere. And an ExternalName Service, which Traefik follows to whatever it
  # names, is admitted in those two namespaces alone, whoever asks (ehos-tools' installer).
  #
  # Each request is made with --dry-run=server, so the API server authorizes and admits it in full
  # and nothing is written.
  use Ehos.ClusterCase, async: true

  @moduletag :tmp_dir
  @moduletag evidence: "D-117"

  @writers "ehos-addresses-writers"
  @external_names "ehos-external-names"
  @addresses "ehos-addresses"
  @ingress "ehos-ingress"

  @cert_manager "system:serviceaccount:cert-manager:cert-manager"
  @cloudnative_pg "system:serviceaccount:cnpg-system:cnpg-cloudnative-pg"

  defp service(type \\ "ClusterIP") do
    spec =
      if type == "ExternalName",
        do: %{"type" => "ExternalName", "externalName" => "example.com"},
        else: %{"ports" => [%{"port" => 80}], "selector" => %{"a" => "b"}}

    %{
      "apiVersion" => "v1",
      "kind" => "Service",
      "metadata" => %{"name" => "probe"},
      "spec" => spec
    }
  end

  defp ingress do
    %{
      "apiVersion" => "networking.k8s.io/v1",
      "kind" => "Ingress",
      "metadata" => %{"name" => "probe"},
      "spec" => %{
        "rules" => [
          %{
            "host" => "ehos.localhost",
            "http" => %{
              "paths" => [
                %{
                  "path" => "/",
                  "pathType" => "Prefix",
                  "backend" => %{"service" => %{"name" => "probe", "port" => %{"number" => 80}}}
                }
              ]
            }
          }
        ]
      }
    }
  end

  # A binding of a role the account holds itself, so RBAC's escalation check admits it and only
  # the policy decides; cert-manager may create no RoleBinding at all.
  defp role_binding do
    %{
      "apiVersion" => "rbac.authorization.k8s.io/v1",
      "kind" => "RoleBinding",
      "metadata" => %{"name" => "probe"},
      "roleRef" => %{
        "apiGroup" => "rbac.authorization.k8s.io",
        "kind" => "ClusterRole",
        "name" => "cnpg-cloudnative-pg"
      },
      "subjects" => [%{"kind" => "ServiceAccount", "name" => "default", "namespace" => "default"}]
    }
  end

  defp certificate(environment) do
    %{
      "apiVersion" => "cert-manager.io/v1",
      "kind" => "Certificate",
      "metadata" => %{
        "name" => "probe",
        "labels" => %{"ehos.empowered.house/environment" => environment}
      },
      "spec" => %{
        "secretName" => "ehos-tls-probe",
        "dnsNames" => ["ledger.#{environment}.ehos.localhost"],
        "issuerRef" => %{"name" => "ehos-local-ca", "kind" => "ClusterIssuer"}
      }
    }
  end

  test "cert-manager's and CloudNativePG's service accounts write no Service, Ingress or RoleBinding in either",
       %{tmp_dir: dir} do
    # Each account's requests in a namespace are asked in one go (#978).
    for account <- [@cert_manager, @cloudnative_pg], namespace <- [@addresses, @ingress] do
      manifests = [service(), ingress(), role_binding()]

      for {manifest, result} <-
            Enum.zip(manifests, create_each_as(account, namespace, manifests, dir)) do
        # Where RBAC already refuses, the policy is not asked; where it admits, the policy refuses.
        assert result == {:denied, @writers} or match?({:forbidden, _}, result),
               "#{account} wrote a #{manifest["kind"]} in #{namespace}: #{inspect(result)}"

        # Each may write these anywhere (cert-manager's ACME solvers, CloudNativePG's instances),
        # so here it is the policy that refuses.
        if {account, manifest["kind"]} in [
             {@cert_manager, "Service"},
             {@cert_manager, "Ingress"},
             {@cloudnative_pg, "Service"},
             {@cloudnative_pg, "RoleBinding"}
           ] do
          assert result == {:denied, @writers},
                 "the policy did not refuse #{account} a #{manifest["kind"]} in #{namespace}"
        end
      end
    end
  end

  # CloudNativePG may run commands in any pod (pods/exec); in Traefik's, it would hold Traefik's
  # token and could stop what every request goes through.
  test "CloudNativePG's service account runs no command in Traefik's pod" do
    assert as(@cloudnative_pg, ["-n", @ingress, "exec", "deploy/traefik", "--", "true"]) ==
             {:denied, @writers}
  end

  # Traefik reports where each Ingress it serves is reachable: the addresses in ehos-addresses, and
  # the console's in ehos-ingress where TLS ends in front of it (#846). It updates the status
  # whole, as its role allows, never patches it.
  test "Traefik writes its Ingresses' status in either, and nothing else of them", %{tmp_dir: dir} do
    traefik = "system:serviceaccount:#{@ingress}:traefik"
    name = "cluster-test-status-#{System.unique_integer([:positive])}"

    for namespace <- [@addresses, @ingress] do
      kubectl!([
        "-n",
        namespace,
        "create",
        "-f",
        write!(put_in(ingress(), ["metadata", "name"], name), dir)
      ])

      on_exit(fn -> kubectl(["-n", namespace, "delete", "ingress", name, "--wait=false"]) end)

      # Without its version: Traefik serves the Ingress and may write its status after the read,
      # and a replace of the version read would then be a conflict, neither allowed nor refused.
      made =
        kubectl!(["-n", namespace, "get", "ingress", name, "-o", "json"])
        |> Jason.decode!()
        |> update_in(["metadata"], &Map.delete(&1, "resourceVersion"))

      reported =
        put_in(made, ["status"], %{"loadBalancer" => %{"ingress" => [%{"ip" => "192.0.2.1"}]}})

      replace = ["-n", namespace, "replace", "--dry-run=server", "-f"]

      result = as(traefik, replace ++ [write!(reported, dir), "--subresource=status"])

      assert result == :allowed,
             "Traefik could not write an Ingress's status in #{namespace}: #{inspect(result)}"

      relabelled = put_in(made, ["metadata", "labels"], %{"cluster-test" => "x"})
      result = as(traefik, replace ++ [write!(relabelled, dir)])

      assert result == {:denied, @writers} or match?({:forbidden, _}, result),
             "Traefik changed an Ingress in #{namespace}: #{inspect(result)}"
    end
  end

  test "cert-manager issues an address's certificate there, for the environment its label names",
       %{
         tmp_dir: dir
       } do
    assert create_as(@cert_manager, @addresses, certificate("production"), dir) == :allowed
  end

  # A namespaceSelector skips no cluster-scoped object but a namespace: matched, cainjector's
  # write of an authority into a webhook's configuration would be refused, and with it every
  # webhook cert-manager and CloudNativePG serve, once their certificates renew.
  test "a service account's write to a cluster-scoped object is not the policy's" do
    assert as("system:serviceaccount:cert-manager:cert-manager-cainjector", [
             "label",
             "validatingwebhookconfiguration",
             "cert-manager-webhook",
             "cluster-test=probe",
             "--overwrite",
             "--dry-run=server"
           ]) == :allowed
  end

  # The operator may delete namespaces, the ones it made.
  test "the operator deletes neither namespace" do
    for namespace <- [@addresses, @ingress] do
      assert {:denied, _policy} =
               as(service_account("operator"), [
                 "delete",
                 "namespace",
                 namespace,
                 "--dry-run=server"
               ]),
             "the operator could delete #{namespace}"
    end
  end

  test "an ExternalName Service is admitted only in ehos-addresses and ehos-ingress, whoever asks",
       %{tmp_dir: dir} do
    path = write!(service("ExternalName"), dir)

    for namespace <- ["default", namespace(), "kube-system"] do
      {output, status} = kubectl(["-n", namespace, "create", "--dry-run=server", "-f", path])

      assert status != 0 and output =~ "ValidatingAdmissionPolicy '#{@external_names}'",
             "an ExternalName Service was admitted in #{namespace}: #{output}"
    end

    # The installation's administrator, whom the writers' policy does not bind.
    assert {_output, 0} = kubectl(["-n", @ingress, "create", "--dry-run=server", "-f", path])
  end
end
