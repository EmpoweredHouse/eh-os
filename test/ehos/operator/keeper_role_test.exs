defmodule Ehos.Operator.KeeperRoleTest do
  # D-171: the operator writes ehos_keeper on every instance, with a certificate, no password, its
  # two predefined roles and nothing else; and lends it, one at a time, an ended session's role
  # that CloudNativePG cannot drop because it owns something, so the keeper's DROP OWNED BY frees
  # the drop.
  #
  # The API is a small in-memory cluster behind Ehos.Operator.KubeMock: each test says what it
  # holds, and reads back what the operator wrote.
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.Operator.{KeeperRole, KubeMock}

  @moduletag evidence: "D-171"

  @owns ~s|while deleting role ehos_s_a with role reconciler: ERROR: role "ehos_s_a" cannot be | <>
          ~s|dropped because some objects depend on it (SQLSTATE 2BP01)|

  setup :verify_on_exit!

  setup do
    {:ok, cluster} = Agent.start_link(fn -> %{} end)
    mock_cluster(cluster)
    %{cluster: cluster}
  end

  test "writes ehos_keeper with a certificate, no password and its two predefined roles", %{
    cluster: cluster
  } do
    assert keep() == {:waits, "CloudNativePG to apply ehos_keeper"}

    assert keeper(cluster) == %{
             "apiVersion" => "postgresql.cnpg.io/v1",
             "kind" => "DatabaseRole",
             "metadata" => %{
               "name" => "shared-ehos-keeper",
               "namespace" => "ehos-data",
               "generation" => 1,
               "labels" => %{
                 "app.kubernetes.io/managed-by" => "ehos-operator",
                 "ehos.empowered.house/resource" => "shared"
               }
             },
             "spec" => %{
               "cluster" => %{"name" => "shared"},
               "name" => "ehos_keeper",
               "comment" =>
                 "EHOS: ends sessions' connections past their end, and reads no schema",
               "login" => true,
               "connectionLimit" => 3,
               "disablePassword" => true,
               "clientCertificate" => %{"enabled" => true},
               "inRoles" => ["pg_signal_backend", "pg_use_reserved_connections"],
               "databaseRoleReclaimPolicy" => "retain"
             }
           }

    applied(cluster)
    assert keep() == {:kept, nil}
    assert KeeperRole.certificate_secret("shared") == "shared-ehos-keeper-client-cert"
  end

  test "lends an ended session's role that owns something, touches it once applied, and takes it out once it is gone",
       %{cluster: cluster} do
    put(cluster, KeeperRole.database_role("shared"))
    applied(cluster)

    put(
      cluster,
      session_role("ehos_s_bbbbbbbbbbbbbbbbbbbb", "shared", deleting: true, owns: true)
    )

    assert keep() == {:waits, "CloudNativePG to apply ehos_keeper as the operator wrote it again"}

    assert keeper(cluster)["spec"]["inRoles"] ==
             ["pg_signal_backend", "pg_use_reserved_connections", "ehos_s_bbbbbbbbbbbbbbbbbbbb"]

    assert keep() == {:waits, "CloudNativePG to apply ehos_keeper"}
    applied(cluster)
    assert keep() == {:kept, "ehos_s_bbbbbbbbbbbbbbbbbbbb"}

    assert %{"ehos.empowered.house/drop-retried" => _at} =
             fetch(cluster, "ehos-s-bbbbbbbbbbbbbbbbbbbb")["metadata"]["annotations"]

    Agent.update(cluster, &Map.delete(&1, "ehos-s-bbbbbbbbbbbbbbbbbbbb"))

    assert keep() == {:waits, "CloudNativePG to apply ehos_keeper as the operator wrote it again"}

    assert keeper(cluster)["spec"]["inRoles"] == [
             "pg_signal_backend",
             "pg_use_reserved_connections"
           ]
  end

  test "lends one role at a time, keeping the one it lent while CloudNativePG still cannot drop it",
       %{cluster: cluster} do
    lent = "ehos_s_zzzzzzzzzzzzzzzzzzzz"
    put(cluster, KeeperRole.database_role("shared", lent))
    applied(cluster)

    for name <- [lent, "ehos_s_aaaaaaaaaaaaaaaaaaaa"],
        do: put(cluster, session_role(name, "shared", deleting: true, owns: true))

    assert keep() == {:kept, lent}

    Agent.update(cluster, &Map.delete(&1, "ehos-s-zzzzzzzzzzzzzzzzzzzz"))
    keep()

    assert keeper(cluster)["spec"]["inRoles"] ==
             ["pg_signal_backend", "pg_use_reserved_connections", "ehos_s_aaaaaaaaaaaaaaaaaaaa"]
  end

  test "lends no role that is not being deleted, owns nothing, or is another instance's", %{
    cluster: cluster
  } do
    put(cluster, KeeperRole.database_role("shared"))
    applied(cluster)
    put(cluster, session_role("ehos_s_aaaaaaaaaaaaaaaaaaaa", "shared", owns: true))
    put(cluster, session_role("ehos_s_bbbbbbbbbbbbbbbbbbbb", "shared", deleting: true))
    put(cluster, session_role("ehos_s_cccccccccccccccccccc", "trial", deleting: true, owns: true))

    assert keep() == {:kept, nil}

    assert keeper(cluster)["spec"]["inRoles"] == [
             "pg_signal_backend",
             "pg_use_reserved_connections"
           ]
  end

  test "puts back what was changed on the keeper's object", %{cluster: cluster} do
    put(cluster, put_in(KeeperRole.database_role("shared"), ["spec", "inRoles"], ["ehos_x_app"]))

    keep()

    assert keeper(cluster)["spec"]["inRoles"] == [
             "pg_signal_backend",
             "pg_use_reserved_connections"
           ]
  end

  test "puts back its sign-in, its certificate and its limit where someone changed them", %{
    cluster: cluster
  } do
    changed =
      KeeperRole.database_role("shared")
      |> put_in(["spec", "login"], false)
      |> put_in(["spec", "connectionLimit"], 0)
      |> put_in(["spec", "clientCertificate"], %{"enabled" => false})

    put(cluster, changed)
    applied(cluster)

    assert keep() == {:waits, "CloudNativePG to apply ehos_keeper as the operator wrote it again"}
    assert keeper(cluster)["spec"] == KeeperRole.database_role("shared")["spec"]
  end

  test "writes nothing for a Cluster being deleted", %{cluster: cluster} do
    deleting = put_in(instance(), ["metadata", "deletionTimestamp"], "2026-11-14T10:00:00Z")

    assert KeeperRole.keep(%K8s.Conn{}, deleting) == :deleting
    refute keeper(cluster)
  end

  test "says what failed when the API does not answer" do
    stub(KubeMock, :get, fn _conn, _api, "DatabaseRole", _namespace, _name ->
      {:error, :timeout}
    end)

    assert {:error, "reading shared-ehos-keeper: " <> _reason} = keep()
  end

  defp keep, do: KeeperRole.keep(%K8s.Conn{}, instance())

  defp instance, do: %{"metadata" => %{"name" => "shared", "namespace" => "ehos-data"}}

  defp keeper(cluster), do: fetch(cluster, "shared-ehos-keeper")

  defp session_role(role, instance, opts) do
    name = String.replace(role, "_", "-")
    metadata = %{"name" => name, "namespace" => "ehos-data", "labels" => session_labels(name)}

    %{
      "apiVersion" => "postgresql.cnpg.io/v1",
      "kind" => "DatabaseRole",
      "metadata" =>
        if(opts[:deleting],
          do: Map.put(metadata, "deletionTimestamp", "2026-11-14T10:00:00Z"),
          else: metadata
        ),
      "spec" => %{"cluster" => %{"name" => instance}, "name" => role, "login" => false},
      "status" => if(opts[:owns], do: %{"applied" => false, "message" => @owns}, else: %{})
    }
  end

  defp session_labels(name),
    do: %{
      "app.kubernetes.io/managed-by" => "ehos-operator",
      "ehos.empowered.house/session" => name
    }

  # What CloudNativePG reports once it has applied the keeper's object as it is now.
  defp applied(cluster) do
    Agent.update(
      cluster,
      &Map.update!(&1, "shared-ehos-keeper", fn role ->
        Map.put(role, "status", %{
          "applied" => true,
          "observedGeneration" => role["metadata"]["generation"]
        })
      end)
    )
  end

  defp fetch(cluster, name), do: Agent.get(cluster, &Map.get(&1, name))

  defp put(cluster, object) do
    object = update_in(object, ["metadata"], &Map.put_new(&1, "generation", 1))
    Agent.update(cluster, &Map.put(&1, object["metadata"]["name"], object))
  end

  # The API server as the operator meets it, for DatabaseRoles in ehos-data: a merge patch of the
  # spec moves the generation; one of the annotations does not.
  defp mock_cluster(cluster) do
    stub(KubeMock, :get, fn _conn, _api, "DatabaseRole", "ehos-data", name ->
      case fetch(cluster, name) do
        nil -> {:error, :not_found}
        object -> {:ok, object}
      end
    end)

    stub(KubeMock, :list, fn _conn, _api, "DatabaseRole", "ehos-data", labels ->
      {:ok,
       cluster
       |> Agent.get(&Map.values/1)
       |> Enum.filter(fn object ->
         Enum.all?(labels, fn {label, value} -> object["metadata"]["labels"][label] == value end)
       end)}
    end)

    stub(KubeMock, :create, fn _conn, manifest ->
      if fetch(cluster, manifest["metadata"]["name"]),
        do: {:error, :already_exists},
        else: put(cluster, manifest)
    end)

    stub(KubeMock, :merge, fn _conn, %{"metadata" => %{"name" => name}}, changes ->
      Agent.update(cluster, &Map.update!(&1, name, fn object -> merged(object, changes) end))
    end)
  end

  defp merged(object, %{"spec" => spec}) do
    object
    |> Map.put("spec", spec)
    |> update_in(["metadata", "generation"], &(&1 + 1))
  end

  defp merged(object, %{"metadata" => %{"annotations" => annotations}}),
    do:
      update_in(
        object,
        ["metadata"],
        &Map.update(&1, "annotations", annotations, fn old -> Map.merge(old, annotations) end)
      )
end
