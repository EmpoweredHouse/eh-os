defmodule Ehos.Cluster.GovernanceAccessTest do
  # D-26 and docs/architecture/cross-cutting/governance-plane-trust.md: the governance plane may write EHOS objects in ehos-system and
  # nothing else, and beyond them only list nodes, quotas and metrics (D-90), and the addresses'
  # certificates (D-162). Each request is made
  # as its service account and authorized by the API server.
  use Ehos.ClusterCase, async: true

  @moduletag evidence: "D-26"
  @moduletag :tmp_dir

  setup do
    %{governance: service_account("governance")}
  end

  describe "the governance plane's service account is refused" do
    test "a pod", %{governance: governance, tmp_dir: dir} do
      pod = %{
        "apiVersion" => "v1",
        "kind" => "Pod",
        "metadata" => %{"name" => "refused"},
        "spec" => %{"containers" => [%{"name" => "c", "image" => "busybox"}]}
      }

      assert {:forbidden, _message} = create_as(governance, namespace(), pod, dir)
    end

    test "a secret", %{governance: governance, tmp_dir: dir} do
      secret = %{"apiVersion" => "v1", "kind" => "Secret", "metadata" => %{"name" => "refused"}}

      assert {:forbidden, _message} = create_as(governance, namespace(), secret, dir)
    end

    test "a network policy", %{governance: governance, tmp_dir: dir} do
      policy = %{
        "apiVersion" => "networking.k8s.io/v1",
        "kind" => "NetworkPolicy",
        "metadata" => %{"name" => "refused"},
        "spec" => %{"podSelector" => %{}}
      }

      assert {:forbidden, _message} = create_as(governance, namespace(), policy, dir)
    end

    test "a namespace", %{governance: governance, tmp_dir: dir} do
      ns = %{"apiVersion" => "v1", "kind" => "Namespace", "metadata" => %{"name" => "refused"}}

      assert {:forbidden, _message} = create_as(governance, namespace(), ns, dir)
    end

    test "EHOS objects outside ehos-system", %{governance: governance, tmp_dir: dir} do
      assert {:forbidden, _message} =
               create_as(governance, "default", environment("refused"), dir)
    end

    # D-28: the operator owns status.
    test "writing the status of EHOS objects", %{governance: governance, tmp_dir: dir} do
      # Each object itself it may patch, which shows the reviews name the resource as its Role does.
      checks =
        for crd <- Ehos.Cluster.manifests(),
            resource = "#{crd.spec.names.plural}.#{crd.spec.group}",
            check <- [
              {"patch", resource, namespace(), []},
              {"patch", resource, namespace(), subresource: "status"},
              {"update", resource, namespace(), subresource: "status"}
            ],
            do: check

      # D-171: it patches an EhosSession too, to move its end (#1606); Ehos.Cluster.SessionRoleTest
      # shows what the admission policy lets it write there.
      # D-170: an EhosResource is the chart's to write; the governance plane only reads it.
      for {{verb, resource, _namespace, opts}, allowed} <- can_i_each(governance, checks, dir) do
        if opts == [] and resource != "ehosresources.ehos.empowered.house" do
          assert allowed, "the governance plane may not #{verb} #{resource}"
        else
          refute allowed, "the governance plane may #{verb} #{resource}#{status_of(opts)}"
        end
      end

      # The operator may write the status it is refused, so the reviews ask about it as RBAC names it.
      status = for {_verb, _resource, _namespace, [subresource: _]} = check <- checks, do: check

      for {{verb, resource, _namespace, _status}, allowed} <-
            can_i_each(service_account("operator"), status, dir) do
        assert allowed, "the operator may not #{verb} #{resource}/status"
      end
    end
  end

  # D-90: beyond EHOS objects, it may list what the installation uses, and nothing more.
  @tag evidence: "D-90"
  test "the governance plane's service account may list nodes, quotas and metrics, and only list",
       %{governance: governance, tmp_dir: dir} do
    # The governance plane lists each with no namespace (Ehos.Installation.ClusterImpl), as
    # it is authorized, so a binding in a namespace could not answer for it; quotas and pod metrics,
    # in a namespace, are asked about there too.
    usage =
      for {resource, namespaces} <- [
            {"nodes", [""]},
            {"nodes.metrics.k8s.io", [""]},
            {"resourcequotas", ["", namespace(), "default"]},
            {"pods.metrics.k8s.io", ["", namespace(), "default"]}
          ],
          namespace <- namespaces,
          verb <- ~w(list get watch create update patch delete deletecollection),
          do: {verb, resource, namespace}

    for {{verb, resource, namespace}, allowed} <- can_i_each(governance, usage, dir) do
      where = if namespace == "", do: "cluster-wide", else: "in #{namespace}"

      assert allowed == (verb == "list"),
             "the governance plane may#{if allowed, do: "", else: " not"} #{verb} #{resource} " <>
               where
    end

    beyond =
      for {verb, resource, opts} <- [
            {"get", "pods", []},
            {"list", "pods", []},
            {"get", "secrets", []},
            {"list", "secrets", []},
            {"list", "configmaps", []},
            {"list", "namespaces", []},
            {"get", "nodes", [subresource: "proxy"]},
            {"get", "pods", [subresource: "log"]},
            {"create", "pods", [subresource: "exec"]}
          ],
          do: {verb, resource, namespace(), opts}

    for {{verb, resource, _namespace, opts}, allowed} <- can_i_each(governance, beyond, dir) do
      refute allowed, "the governance plane may #{verb} #{resource} #{inspect(opts)}"
    end
  end

  # D-162: the addresses' certificates, for the page of the installation's domain, and only listed.
  @tag evidence: "D-162"
  test "the governance plane's service account may list the addresses' certificates, and only list",
       %{governance: governance, tmp_dir: dir} do
    checks =
      for {resource, namespace} <- [
            {"certificates.cert-manager.io", "ehos-addresses"},
            {"certificates.cert-manager.io", namespace()},
            {"certificates.cert-manager.io", ""},
            {"secrets", "ehos-addresses"},
            {"orders.acme.cert-manager.io", "ehos-addresses"},
            {"challenges.acme.cert-manager.io", "ehos-addresses"}
          ],
          verb <- ~w(list get watch create update patch delete),
          do: {verb, resource, namespace, []}

    for {{verb, resource, namespace, _opts}, allowed} <- can_i_each(governance, checks, dir) do
      expected =
        verb == "list" and resource == "certificates.cert-manager.io" and
          namespace == "ehos-addresses"

      assert allowed == expected,
             "the governance plane may#{if allowed, do: "", else: " not"} #{verb} #{resource} " <>
               "in #{if namespace == "", do: "the cluster", else: namespace}"
    end
  end

  test "the governance plane's service account may create EHOS objects in ehos-system", %{
    governance: governance,
    tmp_dir: dir
  } do
    assert create_as(governance, namespace(), environment("allowed"), dir) == :allowed
  end

  # D-55: the server writes EHOS objects, so its container carries the token; the migrations', which
  # need no API, do not. D-99: the same holds for its token for OpenBao, whose audience the API
  # server refuses.
  test "the governance plane's tokens are mounted in the server's container only" do
    pods =
      kubectl!([
        "-n",
        namespace(),
        "get",
        "pods",
        "-l",
        "app.kubernetes.io/component=governance",
        "-o",
        "json"
      ])
      |> Jason.decode!()
      |> Map.fetch!("items")

    assert pods != []

    for pod <- pods do
      # A token reaches a container only through a projected volume, whoever mounts it: its
      # audience, none for the API server's, by volume.
      token_volumes =
        for volume <- pod["spec"]["volumes"] || [],
            source <- get_in(volume, ["projected", "sources"]) || [],
            token = source["serviceAccountToken"],
            into: %{},
            do: {volume["name"], token["audience"]}

      assert Enum.sort(Map.values(token_volumes)) == [nil, "ehos-openbao"]

      for {token_volume, _audience} <- token_volumes do
        mounting =
          for container <- pod["spec"]["containers"] ++ (pod["spec"]["initContainers"] || []),
              mount <- container["volumeMounts"] || [],
              mount["name"] == token_volume or
                mount["mountPath"] == "/var/run/secrets/kubernetes.io/serviceaccount",
              uniq: true,
              do: container["name"]

        assert mounting == ["governance"], "#{token_volume} is mounted in #{inspect(mounting)}"
      end
    end
  end

  defp status_of([]), do: ""
  defp status_of(_status), do: "/status"
end
