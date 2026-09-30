defmodule Ehos.Operator.EnvironmentTest do
  # D-55: what the operator makes for an environment.
  use ExUnit.Case, async: true

  alias Ehos.Operator.Environment

  @moduletag evidence: "D-55"

  doctest Environment

  @settings_json Jason.encode!(%{
                   "quota" => %{"pods" => "20", "requests.cpu" => "2"},
                   "limits" => [%{"type" => "Container", "default" => %{"memory" => "512Mi"}}],
                   "ingressController" => %{
                     "namespace" => "kube-system",
                     "podLabels" => %{"app.kubernetes.io/name" => "traefik"},
                     "ports" => [%{"port" => 8443, "protocol" => "TCP"}]
                   },
                   "dns" => %{
                     "namespace" => "kube-system",
                     "podLabels" => %{"k8s-app" => "kube-dns"},
                     "ports" => [%{"port" => 53, "protocol" => "UDP"}]
                   },
                   "databaseRoles" => %{
                     "ownerConnectionLimit" => 5,
                     "runtimeConnectionLimit" => 20
                   }
                 })

  @image "ghcr.io/empoweredhouse/ehos@sha256:" <> String.duplicate("e", 64)

  defp settings do
    {:ok, settings} =
      Environment.settings(
        @settings_json,
        {"ehos-system", "ehos-operator"},
        "ehos-operator-namespace",
        @image
      )

    settings
  end

  defp labels(manifest), do: manifest["metadata"]["labels"]

  describe "the namespace" do
    test "is ehos-env-<name>, labelled as the operator's and the environment's" do
      namespace = Environment.namespace("production")

      assert namespace["metadata"]["name"] == "ehos-env-production"
      assert labels(namespace)["app.kubernetes.io/managed-by"] == "ehos-operator"
      assert labels(namespace)["ehos.empowered.house/environment"] == "production"
    end

    test "enforces, audits and warns Pod Security restricted, and names no version" do
      pod_security =
        for {"pod-security.kubernetes.io/" <> mode, level} <- labels(Environment.namespace("p")),
            into: %{},
            do: {mode, level}

      assert pod_security == %{
               "enforce" => "restricted",
               "audit" => "restricted",
               "warn" => "restricted"
             }
    end

    test "is recognised as the operator's only for the environment it was made for" do
      namespace = Environment.namespace("production")

      assert Environment.ours?(namespace, "production")
      refute Environment.ours?(namespace, "staging")
      refute Environment.ours?(%{"metadata" => %{"name" => "ehos-env-production"}}, "production")

      refute Environment.ours?(
               put_in(namespace, ["metadata", "labels", "app.kubernetes.io/managed-by"], "Helm"),
               "production"
             )
    end
  end

  test "the RoleBinding binds the namespace role to the operator's own account, and nothing else" do
    binding = Environment.role_binding("production", settings())

    assert binding["metadata"]["namespace"] == "ehos-env-production"

    assert binding["roleRef"] == %{
             "apiGroup" => "rbac.authorization.k8s.io",
             "kind" => "ClusterRole",
             "name" => "ehos-operator-namespace"
           }

    assert binding["subjects"] == [
             %{
               "kind" => "ServiceAccount",
               "name" => "ehos-operator",
               "namespace" => "ehos-system"
             }
           ]
  end

  describe "the contents" do
    setup do
      contents = Environment.contents("production", settings())

      %{
        contents: contents,
        by_name: Map.new(contents, &{{&1["kind"], &1["metadata"]["name"]}, &1})
      }
    end

    test "are in the environment's namespace, each labelled as the operator's", %{
      contents: contents
    } do
      for manifest <- contents do
        assert manifest["metadata"]["namespace"] == "ehos-env-production"
        assert labels(manifest)["app.kubernetes.io/managed-by"] == "ehos-operator"
        assert labels(manifest)["ehos.empowered.house/environment"] == "production"
      end
    end

    test "carry the chart's quota and limits", %{by_name: by_name} do
      assert by_name[{"ResourceQuota", "ehos-environment"}]["spec"] ==
               %{"hard" => %{"pods" => "20", "requests.cpu" => "2"}}

      assert by_name[{"LimitRange", "ehos-environment"}]["spec"]["limits"] ==
               [%{"type" => "Container", "default" => %{"memory" => "512Mi"}}]
    end

    test "deny every pod's traffic both ways, then allow the namespace itself", %{
      by_name: by_name
    } do
      deny = by_name[{"NetworkPolicy", "ehos-default-deny"}]["spec"]

      assert deny == %{"podSelector" => %{}, "policyTypes" => ["Ingress", "Egress"]}

      same = by_name[{"NetworkPolicy", "ehos-allow-same-namespace"}]["spec"]
      assert same["podSelector"] == %{}
      assert same["ingress"] == [%{"from" => [%{"podSelector" => %{}}]}]
      assert same["egress"] == [%{"to" => [%{"podSelector" => %{}}]}]
    end

    test "allow egress to DNS and to the ingress controller's TLS port, and nowhere else", %{
      contents: contents,
      by_name: by_name
    } do
      dns = by_name[{"NetworkPolicy", "ehos-allow-dns"}]["spec"]

      assert dns["policyTypes"] == ["Egress"]

      assert dns["egress"] == [
               %{
                 "to" => [
                   %{
                     "namespaceSelector" => %{
                       "matchLabels" => %{"kubernetes.io/metadata.name" => "kube-system"}
                     },
                     "podSelector" => %{"matchLabels" => %{"k8s-app" => "kube-dns"}}
                   }
                 ],
                 "ports" => [%{"port" => 53, "protocol" => "UDP"}]
               }
             ]

      ingress = by_name[{"NetworkPolicy", "ehos-allow-ingress-controller"}]["spec"]
      assert [%{"ports" => [%{"port" => 8443, "protocol" => "TCP"}]}] = ingress["egress"]
      refute Map.has_key?(ingress, "ingress")

      policies = for %{"kind" => "NetworkPolicy"} = policy <- contents, do: policy
      assert length(policies) == 4
    end
  end

  describe "settings" do
    test "are read from the chart's JSON" do
      settings = settings()

      assert settings.service_account == {"ehos-system", "ehos-operator"}
      assert settings.namespace_role == "ehos-operator-namespace"
      assert settings.quota == %{"pods" => "20", "requests.cpu" => "2"}
      assert settings.dns["namespace"] == "kube-system"
    end

    test "are refused, saying why, when a key is missing or of the wrong kind" do
      base = Jason.decode!(@settings_json)

      for {change, message} <- [
            {&Map.delete(&1, "quota"), "have no quota"},
            {&Map.put(&1, "limits", %{}), "limits is not a list"},
            {&Map.delete(&1, "dns"), "have no dns"},
            {&put_in(&1, ["ingressController", "ports"], 8443),
             "ingressController.ports is missing or not a list"},
            {&update_in(&1, ["dns"], fn dns -> Map.delete(dns, "namespace") end),
             "dns.namespace is missing or not a string"},
            {&Map.delete(&1, "databaseRoles"), "have no databaseRoles"},
            {&put_in(&1, ["databaseRoles", "ownerConnectionLimit"], 0),
             "databaseRoles.ownerConnectionLimit is not a positive integer"}
          ] do
        json = base |> change.() |> Jason.encode!()
        assert {:error, reason} = Environment.settings(json, {"ns", "sa"}, "role", @image)
        assert reason =~ message
      end

      assert {:error, "the environment settings are not a JSON object"} =
               Environment.settings("[]", {"ns", "sa"}, "role", @image)

      assert {:error, _} = Environment.settings("{", {"ns", "sa"}, "role", @image)
    end

    test "are read from the operator pod's environment, which must name all five variables" do
      env = %{
        "EHOS_ENVIRONMENT_SETTINGS" => @settings_json,
        "EHOS_OPERATOR_SERVICE_ACCOUNT" => "ehos-operator",
        "EHOS_NAMESPACE_ROLE" => "ehos-operator-namespace",
        "BONNY_POD_NAMESPACE" => "ehos-system",
        "EHOS_IMAGE" => @image
      }

      assert {:ok, settings} = Environment.from_env(env)
      assert settings.service_account == {"ehos-system", "ehos-operator"}
      assert settings.image == @image
      assert {settings.owner_connection_limit, settings.runtime_connection_limit} == {5, 20}

      assert {:error, message} =
               Environment.from_env(Map.drop(env, ["EHOS_NAMESPACE_ROLE", "BONNY_POD_NAMESPACE"]))

      assert message =~ "lacks EHOS_NAMESPACE_ROLE, BONNY_POD_NAMESPACE"

      assert {:error, _} = Environment.from_env(Map.put(env, "EHOS_OPERATOR_SERVICE_ACCOUNT", ""))
    end
  end
end
