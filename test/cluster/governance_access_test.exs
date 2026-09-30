defmodule Ehos.Cluster.GovernanceAccessTest do
  # D-26 and ARCHITECTURE.md §5.8: the governance plane may write EHOS objects in ehos-system and
  # nothing else. Each request is made as its service account and authorized by the API server.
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
    test "writing the status of EHOS objects", %{governance: governance} do
      for resource <- ehos_resources(), verb <- ["patch", "update"] do
        refute can_i?(governance, verb, resource, namespace(), subresource: "status"),
               "the governance plane may #{verb} #{resource}/status"
      end
    end
  end

  test "the governance plane's service account may create EHOS objects in ehos-system", %{
    governance: governance,
    tmp_dir: dir
  } do
    assert create_as(governance, namespace(), environment("allowed"), dir) == :allowed
  end

  # D-55: the server writes EHOS objects, so its container carries the token; the migrations', which
  # need no API, do not.
  test "the governance plane's token is mounted in the server's container only" do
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
      # The token reaches a container only through a projected volume, whoever mounts it.
      token_volumes =
        for volume <- pod["spec"]["volumes"] || [],
            source <- get_in(volume, ["projected", "sources"]) || [],
            Map.has_key?(source, "serviceAccountToken"),
            do: volume["name"]

      assert [token_volume] = token_volumes

      mounting =
        for container <- pod["spec"]["containers"] ++ (pod["spec"]["initContainers"] || []),
            mount <- container["volumeMounts"] || [],
            mount["name"] == token_volume or
              mount["mountPath"] == "/var/run/secrets/kubernetes.io/serviceaccount",
            do: container["name"]

      assert mounting == ["governance"]
    end
  end
end
