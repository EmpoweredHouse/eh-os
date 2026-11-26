defmodule Ehos.Operator.SessionTest do
  # D-171: a session's role is made from its EhosSession as one more role of its binding, holding
  # the verifier the session carries, a member of one group of the binding's schema, and dropped
  # with its object; its end takes its sign-in and its group.
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias Ehos.Cluster.V1Alpha1.EhosSession
  alias Ehos.Operator.{Binding, Session}

  @moduletag evidence: "D-171"

  doctest Session

  @binding %Binding{
    application: "ledger",
    environment: "production",
    resource: "shared",
    schema: "ehos_ledger_production"
  }

  @role "ehos_s_k3v9q0w2m7d1x8c4b6na"

  defp verifier(iterations \\ 4096, salt \\ :crypto.strong_rand_bytes(16)) do
    key = fn -> Base.encode64(:crypto.strong_rand_bytes(32)) end
    "SCRAM-SHA-256$#{iterations}:#{Base.encode64(salt)}$#{key.()}:#{key.()}"
  end

  defp object(spec \\ %{}) do
    %{
      "metadata" => %{
        "name" => "ehos-s-k3v9q0w2m7d1x8c4b6na",
        "creationTimestamp" => "2026-11-13T10:00:00Z"
      },
      "spec" =>
        Map.merge(
          %{
            "application" => "ledger",
            "environment" => "production",
            "level" => "read",
            "role" => @role,
            "verifier" => verifier(),
            "publicKey" => "AAAA",
            "end" => "2026-11-13T11:00:00Z"
          },
          spec
        )
    }
  end

  describe "a session" do
    test "is read from its EhosSession" do
      object = object()

      assert Session.from_object(object) ==
               {:ok,
                %Session{
                  name: "ehos-s-k3v9q0w2m7d1x8c4b6na",
                  role: @role,
                  application: "ledger",
                  environment: "production",
                  level: :read,
                  verifier: object["spec"]["verifier"],
                  end: ~U[2026-11-13 11:00:00Z],
                  created: ~U[2026-11-13 10:00:00Z]
                }}
    end

    test "is refused when a field is not one the operator writes into an object or SQL" do
      for spec <- [
            %{"role" => "ehos_s_short"},
            %{"role" => "ehos_ledger_production_read"},
            %{"level" => "admin"},
            %{"application" => "Ledger"},
            %{"environment" => "pro duction"},
            %{"verifier" => "a password"},
            %{"end" => "tomorrow"}
          ] do
        assert {:error, _message} = Session.from_object(object(spec)), inspect(spec)
      end
    end

    test "is refused when its object is not named after its role" do
      object = put_in(object(), ["metadata", "name"], "ehos-s-aaaaaaaaaaaaaaaaaaaa")

      assert {:error, _message} = Session.from_object(object)
    end

    test "lies within the ceiling only when its end is at most that long after its creation" do
      {:ok, session} = Session.from_object(object())

      assert Session.within?(session, 3600)
      refute Session.within?(session, 3599)
    end
  end

  describe "the role" do
    setup do
      {:ok, session} = Session.from_object(object(%{"level" => "write"}))
      %{session: session}
    end

    test "signs in until the session's end, within 3 connections, as a member of one group", %{
      session: session
    } do
      assert Session.database_role(session, @binding) == %{
               "apiVersion" => "postgresql.cnpg.io/v1",
               "kind" => "DatabaseRole",
               "metadata" => %{
                 "name" => "ehos-s-k3v9q0w2m7d1x8c4b6na",
                 "namespace" => "ehos-data",
                 "labels" => %{
                   "app.kubernetes.io/managed-by" => "ehos-operator",
                   "ehos.empowered.house/application" => "ledger",
                   "ehos.empowered.house/environment" => "production",
                   "ehos.empowered.house/session" => "ehos-s-k3v9q0w2m7d1x8c4b6na",
                   "ehos.empowered.house/schema" => "ehos_ledger_production"
                 }
               },
               "spec" => %{
                 "cluster" => %{"name" => "shared"},
                 "name" => @role,
                 "comment" => "EHOS: a database session on ledger in production, write",
                 "login" => true,
                 "connectionLimit" => 3,
                 "validUntil" => "2026-11-13T11:00:00Z",
                 "inRoles" => ["ehos_ledger_production_write"],
                 "databaseRoleReclaimPolicy" => "delete",
                 "passwordSecret" => %{"name" => "ehos-role-ehos-s-k3v9q0w2m7d1x8c4b6na"}
               }
             }
    end

    test "holds the verifier the session carries, never a password", %{session: session} do
      secret = Session.secret(session, @binding)

      assert secret["stringData"] == %{"username" => @role, "password" => session.verifier}
      assert secret["metadata"]["name"] == "ehos-role-ehos-s-k3v9q0w2m7d1x8c4b6na"
      assert secret["metadata"]["labels"]["cnpg.io/reload"] == "true"
      assert secret["type"] == "kubernetes.io/basic-auth"
    end
  end

  describe "an end" do
    test "takes the role's sign-in and group, and its validUntil to that moment" do
      role = %{"spec" => %{"validUntil" => "2026-11-13T11:00:00Z"}}

      assert Session.ending(role, ~U[2026-11-13 10:30:00.123Z]) == %{
               "spec" => %{
                 "login" => false,
                 "inRoles" => [],
                 "validUntil" => "2026-11-13T10:30:00Z"
               }
             }
    end

    test "never moves validUntil later, which the admission policy would refuse" do
      role = %{"spec" => %{"validUntil" => "2026-11-13T11:00:00Z"}}

      assert Session.ending(role, ~U[2026-11-13 12:00:00Z])["spec"]["validUntil"] ==
               "2026-11-13T11:00:00Z"
    end

    test "moved earlier while the session lives moves the role's validUntil, never later" do
      {:ok, session} = Session.from_object(object(%{"end" => "2026-11-13T10:30:00Z"}))
      role = fn until -> %{"spec" => %{"validUntil" => until}} end

      assert Session.moved_end(role.("2026-11-13T11:00:00Z"), session) ==
               %{"spec" => %{"validUntil" => "2026-11-13T10:30:00Z"}}

      assert Session.moved_end(role.("2026-11-13T10:30:00Z"), session) == nil
      assert Session.moved_end(role.("2026-11-13T10:00:00Z"), session) == nil
      assert Session.moved_end(%{"spec" => %{}}, session) == nil
    end

    test "is seen in the role's object" do
      assert Session.ended?(%{"spec" => %{"login" => false, "inRoles" => []}})
      refute Session.ended?(%{"spec" => %{"login" => false, "inRoles" => ["g"]}})
      refute Session.ended?(%{"spec" => %{"login" => true, "inRoles" => []}})
    end
  end

  describe "CloudNativePG's status" do
    test "says the role is applied only for the object's current generation" do
      assert Session.applied?(%{
               "metadata" => %{"generation" => 2},
               "status" => %{"applied" => true, "observedGeneration" => 2}
             })

      refute Session.applied?(%{
               "metadata" => %{"generation" => 2},
               "status" => %{"applied" => true, "observedGeneration" => 1}
             })
    end

    test "says when the instance could not read the role's Secret" do
      message =
        ~s(secrets "ehos-role-ehos-s-x" is forbidden: User "system:serviceaccount:ehos-data:shared" ) <>
          ~s(cannot get resource "secrets" in API group "" in the namespace "ehos-data")

      assert Session.secret_unread?(%{"status" => %{"applied" => false, "message" => message}})
      refute Session.secret_unread?(%{"status" => %{"applied" => false, "message" => "other"}})
      refute Session.secret_unread?(%{"status" => %{"applied" => true}})
    end
  end

  describe "a verifier" do
    property "is taken in every form a SCRAM-SHA-256 client makes within the bounds" do
      check all(
              iterations <- integer(4096..100_000),
              salt <- binary(min_length: 9, max_length: 66)
            ) do
        assert Ehos.Cluster.scram_verifier?(verifier(iterations, salt))
      end
    end

    test "is refused with anything before or after it, a line's end among them" do
      verifier = verifier()

      for value <- [verifier <> "\n", " " <> verifier, verifier <> " ", "x" <> verifier] do
        refute Ehos.Cluster.scram_verifier?(value), inspect(value)
      end
    end

    test "is refused in unpadded base64, which CloudNativePG would hash as a password" do
      unpadded = fn bytes -> Base.encode64(:crypto.strong_rand_bytes(bytes), padding: false) end

      refute Ehos.Cluster.scram_verifier?(
               "SCRAM-SHA-256$4096:#{unpadded.(16)}$#{unpadded.(32)}:#{unpadded.(32)}"
             )
    end

    test "is refused with an iteration count out of bounds, or keys that are not 32 bytes" do
      key = Base.encode64(:crypto.strong_rand_bytes(32))
      short = Base.encode64(:crypto.strong_rand_bytes(31))
      salt = Base.encode64(:crypto.strong_rand_bytes(16))

      for value <- [
            "SCRAM-SHA-256$4095:#{salt}$#{key}:#{key}",
            "SCRAM-SHA-256$100001:#{salt}$#{key}:#{key}",
            "SCRAM-SHA-256$4096:#{salt}$#{short}:#{key}",
            "SCRAM-SHA-256$4096:#{salt}$#{key}",
            "SCRAM-SHA-1$4096:#{salt}$#{key}:#{key}"
          ] do
        refute Ehos.Cluster.scram_verifier?(value), value
      end
    end

    test "is held by the kind's schema with the same pattern" do
      spec = EhosSession.manifest().schema.openAPIV3Schema.properties.spec
      assert spec.properties.verifier.pattern == Ehos.Cluster.scram_verifier()
      assert spec.properties.role.pattern == Ehos.Cluster.session_role()
    end
  end
end
