defmodule Ehos.DataAccess.ClusterTest do
  # D-171: the governance plane creates an EhosSession in ehos-system, moves its end, deletes it and
  # lists them, over HTTPS against a fake API server.
  use ExUnit.Case, async: true, group: :kubernetes_api
  use Hammox.Protect, module: Ehos.DataAccess.ClusterImpl, behaviour: Ehos.DataAccess.Cluster

  import Ehos.FakeKubernetes, only: [respond: 3, status: 4]

  alias Ehos.FakeKubernetes

  @moduletag :tmp_dir

  @path "/apis/ehos.empowered.house/v1alpha1/namespaces/ehos-system/ehossessions"
  @name "ehos-s-k3v9q0w2m7d1x8c4b6na"

  setup do
    Hammox.stub_with(Ehos.Cluster.ClientMock, Ehos.Cluster.ClientImpl)
    :ok
  end

  defp serve(%{tmp_dir: dir}, handler) do
    %{kubeconfig: path} = FakeKubernetes.start!(dir, handler)

    Hammox.stub(Ehos.Environments.SettingsMock, :cluster_conn, fn ->
      {:kubeconfig, path, "fake"}
    end)
  end

  defp recording(context, answer \\ &respond(&1, 200, &1.assigns.body)) do
    test = self()

    serve(context, fn conn ->
      send(test, {conn.method, conn.request_path, conn.assigns.body})
      answer.(conn)
    end)
  end

  test "creates a session's object with its spec, named for its role", context do
    recording(context)
    spec = %{"application" => "ledger", "role" => "ehos_s_k3v9q0w2m7d1x8c4b6na"}

    assert create_session(@name, spec) == :ok

    assert_received {"POST", @path, body}

    assert body == %{
             "apiVersion" => "ehos.empowered.house/v1alpha1",
             "kind" => "EhosSession",
             "metadata" => %{"name" => @name, "namespace" => "ehos-system"},
             "spec" => spec
           }
  end

  test "moves a session's end with a merge patch, to the second", context do
    recording(context)

    assert end_session(@name, ~U[2026-11-14 10:00:00.123456Z]) == :ok

    assert_received {"PATCH", path, %{"spec" => %{"end" => "2026-11-14T10:00:00Z"}}}
    assert path == @path <> "/" <> @name
  end

  test "deletes a session's object, and takes one already gone as deleted", context do
    recording(context, &status(&1, 404, "NotFound", "not found"))

    assert delete_session(@name) == :ok
    assert end_session(@name, DateTime.utc_now()) == :ok
    assert_received {"DELETE", _path, _body}
  end

  test "lists every session in ehos-system", context do
    item = %{"metadata" => %{"name" => @name}}
    recording(context, &respond(&1, 200, %{"kind" => "EhosSessionList", "items" => [item]}))

    assert list_sessions() == {:ok, [item]}
    assert_received {"GET", @path, _body}
  end

  test "says the API server's refusal of a create", context do
    recording(context, &status(&1, 409, "AlreadyExists", "exists"))

    assert create_session(@name, %{"role" => "ehos_s_k3v9q0w2m7d1x8c4b6na"}) ==
             {:error, :already_exists}
  end

  describe "a TokenReview" do
    @reviews "/apis/authentication.k8s.io/v1/tokenreviews"
    @account "system:serviceaccount:ehos-system:ehos-gateway"

    test "answers the token's account for the audience the API server confirms", context do
      recording(context, fn conn ->
        respond(conn, 201, %{
          "status" => %{
            "authenticated" => true,
            "user" => %{"username" => @account},
            "audiences" => ["ehos-governance-internal"]
          }
        })
      end)

      assert review_token("a-token", "ehos-governance-internal") == {:ok, @account}

      assert_received {"POST", @reviews,
                       %{
                         "spec" => %{
                           "token" => "a-token",
                           "audiences" => ["ehos-governance-internal"]
                         }
                       }}
    end

    test "refuses a token the API server does not take, or takes for another audience", context do
      recording(context, fn conn ->
        respond(conn, 201, %{"status" => %{"authenticated" => false, "error" => "invalid"}})
      end)

      assert review_token("a-token", "ehos-governance-internal") == {:error, :unauthenticated}
    end

    test "refuses a token whose confirmed audience is another", context do
      recording(context, fn conn ->
        respond(conn, 201, %{
          "status" => %{
            "authenticated" => true,
            "user" => %{"username" => @account},
            "audiences" => ["https://kubernetes.default.svc"]
          }
        })
      end)

      assert review_token("a-token", "ehos-governance-internal") == {:error, :unauthenticated}
    end

    test "says when the API server refuses the review itself", context do
      recording(context, &status(&1, 403, "Forbidden", "cannot create tokenreviews"))

      assert {:error, _reason} = review_token("a-token", "ehos-governance-internal")
    end
  end
end
