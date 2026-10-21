defmodule Ehos.SecretsTest do
  # The secrets people supply for an application (D-99, D-103, #503): who may set, list and delete
  # them, what OpenBao is asked, and what EHOS and its audit record keep, which is never a value
  # (FM-24).
  use Ehos.DataCase, async: true, group: :office_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Cluster.SecretStore
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments.Templates
  alias Ehos.Secrets
  alias Ehos.Secrets.{Secret, Version}

  @moduletag evidence: "D-103"

  @value "smtp-password-that-must-not-leak"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator)
    application = Repo.get!(Ehos.Applications.Application, version.application_id)
    production = environment_fixture(%{type: "production"})
    staging = environment_fixture(%{type: "production"})
    {:ok, template} = Templates.create(Scope.for_person(administrator), %{"name" => "sandbox"})

    %{
      admin: Scope.for_person(administrator),
      application: application,
      production: production,
      staging: staging,
      template: template
    }
  end

  # OpenBao as the governance plane meets it: a login, then each version numbered from 1 per path.
  # Every request reaches the test, body and all, so a test can see what was sent.
  defp openbao do
    test = self()
    {:ok, versions} = Agent.start_link(fn -> %{} end)

    Req.Test.stub(SecretStore, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test, {:openbao, conn.method, conn.request_path, body})

      case {conn.method, conn.request_path} do
        {"POST", "/v1/auth/kubernetes/login"} ->
          Req.Test.json(conn, %{"auth" => %{"client_token" => "governance-token"}})

        {"POST", "/v1/ehos/data/" <> path} ->
          Req.Test.json(conn, %{"data" => %{"version" => next_version(versions, path)}})

        {"DELETE", "/v1/ehos/metadata/" <> _path} ->
          Plug.Conn.send_resp(conn, 204, "")
      end
    end)
  end

  defp next_version(versions, path) do
    Agent.get_and_update(versions, fn known ->
      version = Map.get(known, path, 0) + 1
      {version, Map.put(known, path, version)}
    end)
  end

  defp events(action),
    do: Repo.all(from e in Event, where: e.action == ^action, order_by: e.occurred_at)

  defp person_with(role, scope) do
    person = person_fixture()
    bind_role(person, role, scope)
    Scope.for_person(person)
  end

  # #506: a crash is logged with where it was, and never with an argument, where a value may be.
  test "log_crash names the module and the frames, with arguments counted, never shown" do
    stacktrace = [
      {Ehos.Secrets, :set, ["ledger", %{"value" => "the-hidden-value"}],
       [file: ~c"lib/ehos/secrets.ex", line: 7]},
      {fn -> :ok end, ["the-hidden-value"], [file: ~c"lib/ehos/secrets.ex", line: 9]}
    ]

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        Secrets.log_crash(
          "Setting a secret failed",
          %ArgumentError{message: "the-hidden-value"},
          stacktrace
        )

        Secrets.log_crash("Setting a secret failed", :exit, stacktrace)
      end)

    assert log =~ "Setting a secret failed: ArgumentError"
    assert log =~ "Setting a secret failed: exit"
    assert log =~ "Ehos.Secrets.set/2"
    assert log =~ "lib/ehos/secrets.ex:7"
    refute log =~ "the-hidden-value"
  end

  describe "setting a value" do
    test "writes a new version to OpenBao at the environment's path, and keeps no value", c do
      openbao()

      assert {:ok, %{version: 1}} =
               Secrets.set(
                 c.admin,
                 c.application.name,
                 {:environment, c.production.name},
                 "smtp_password",
                 @value
               )

      path = "environments/#{c.production.name}/#{c.application.name}/smtp_password"
      assert_received {:openbao, "POST", "/v1/auth/kubernetes/login", login}
      assert Jason.decode!(login) == %{"role" => "ehos-governance", "jwt" => "test-jwt"}
      assert_received {:openbao, "POST", "/v1/ehos/data/" <> ^path, body}
      assert Jason.decode!(body) == %{"data" => %{"value" => @value}}

      # Rotation is a new version; each is recorded with who set it.
      assert {:ok, %{version: 2}} =
               Secrets.set(
                 c.admin,
                 c.application.name,
                 {:environment, c.production.name},
                 "smtp_password",
                 "another"
               )

      assert [%Secret{current_version: 2, path: ^path}] = Repo.all(Secret)
      assert [1, 2] = Repo.all(from v in Version, order_by: v.version, select: v.version)

      # FM-24: no row anywhere holds the value.
      for event <- events("secret.set") do
        refute inspect(event) =~ @value
        assert event.outcome == :allowed
        assert event.details["name"] == "smtp_password"
      end

      assert [%{details: %{"version" => 1}}, %{details: %{"version" => 2}}] = events("secret.set")
    end

    test "as a template's default, at the template's path", c do
      openbao()

      assert {:ok, %{version: 1, secret: secret}} =
               Secrets.set(
                 c.admin,
                 c.application.name,
                 {:template, "sandbox"},
                 "smtp_password",
                 @value
               )

      assert secret.template_id == c.template.id
      assert secret.environment_id == nil
      assert secret.path == "templates/sandbox/#{c.application.name}/smtp_password"
    end

    test "one environment's value is not another's, though the name is the same (FM-23)", c do
      openbao()

      {:ok, _} =
        Secrets.set(
          c.admin,
          c.application.name,
          {:environment, c.production.name},
          "smtp_password",
          "prod"
        )

      {:ok, _} =
        Secrets.set(
          c.admin,
          c.application.name,
          {:environment, c.staging.name},
          "smtp_password",
          "stage"
        )

      assert Repo.all(from s in Secret, select: s.path) |> Enum.sort() ==
               Enum.sort([
                 "environments/#{c.production.name}/#{c.application.name}/smtp_password",
                 "environments/#{c.staging.name}/#{c.application.name}/smtp_password"
               ])
    end

    test "refuses a name that is not a word, or one D-56 gives every workload, before OpenBao is asked",
         c do
      Req.Test.stub(SecretStore, fn _conn -> flunk("OpenBao was asked") end)

      for name <- [
            "SMTP",
            "1st",
            "a-b",
            String.duplicate("a", 64),
            "ehos_key",
            "database_url",
            "phx_host",
            "otel_x",
            "secret_key_base",
            7
          ] do
        assert {:error, {:invalid, "name", _rule}} =
                 Secrets.set(
                   c.admin,
                   c.application.name,
                   {:environment, c.production.name},
                   name,
                   @value
                 ),
               inspect(name)
      end

      assert Repo.all(Secret) == []
      assert [%{reason: "invalid"} | _] = events("secret.set")
    end

    test "refuses an empty value, one over 64 KiB, or one that is not text", c do
      Req.Test.stub(SecretStore, fn _conn -> flunk("OpenBao was asked") end)

      for value <- ["", String.duplicate("a", 65_537), 42, nil] do
        assert {:error, {:invalid, "value", _rule}} =
                 Secrets.set(
                   c.admin,
                   c.application.name,
                   {:environment, c.production.name},
                   "key",
                   value
                 )
      end
    end

    test "is refused secrets_unavailable while OpenBao does not answer, and nothing is kept (FM-29)",
         c do
      Req.Test.stub(SecretStore, &Req.Test.transport_error(&1, :econnrefused))

      assert {:error, :secrets_unavailable} =
               Secrets.set(
                 c.admin,
                 c.application.name,
                 {:environment, c.production.name},
                 "key",
                 @value
               )

      assert Repo.all(Secret) == []
      assert [%{outcome: :refused, reason: "secrets_unavailable"}] = events("secret.set")
    end

    # D-98, #654: as a name that is none, so naming one tells nothing of whether it exists.
    test "is refused in an ephemeral environment of another application, as for a name that is none",
         c do
      openbao()
      other = Repo.insert!(%Ehos.Applications.Application{name: "other6"})

      theirs =
        Repo.insert!(%Ehos.Environments.Environment{
          name: "other-pr-1",
          type: :ephemeral,
          application_id: other.id,
          template_id: c.template.id,
          created_by_id: c.admin.person.id,
          expires_at: DateTime.add(DateTime.utc_now(:second), 3600)
        })

      assert {:error, :not_found} =
               Secrets.set(
                 c.admin,
                 c.application.name,
                 {:environment, theirs.name},
                 "key",
                 @value
               )
    end
  end

  describe "who may (D-103)" do
    test "an application's administrator sets its secrets; a deployer, or the platform's operator, may not",
         c do
      openbao()
      at_app = {:application, c.application.id}

      manager = person_with("ehos.application_administrator", at_app)

      assert {:ok, _} =
               Secrets.set(
                 manager,
                 c.application.name,
                 {:environment, c.production.name},
                 "key",
                 @value
               )

      assert {:ok, _} =
               Secrets.set(manager, c.application.name, {:template, "sandbox"}, "key", @value)

      operator = person_with("ehos.platform_operator", :platform)

      assert {:error, :forbidden} =
               Secrets.set(
                 operator,
                 c.application.name,
                 {:environment, c.production.name},
                 "key",
                 @value
               )

      assert [%{outcome: :refused, reason: "missing_capability"} | _] =
               events("secret.set") |> Enum.filter(&(&1.outcome == :refused))
    end

    test "bound at one environment, it sets that environment's alone, and no template default",
         c do
      openbao()

      manager =
        person_with(
          "ehos.application_administrator",
          {:application, c.application.id, c.staging.id}
        )

      assert {:ok, _} =
               Secrets.set(
                 manager,
                 c.application.name,
                 {:environment, c.staging.name},
                 "key",
                 @value
               )

      assert {:error, :forbidden} =
               Secrets.set(
                 manager,
                 c.application.name,
                 {:environment, c.production.name},
                 "key",
                 @value
               )

      assert {:error, :forbidden} =
               Secrets.set(manager, c.application.name, {:template, "sandbox"}, "key", @value)
    end

    test "a deployer lists the names and versions, never a value, and may not set or delete", c do
      openbao()

      {:ok, _} =
        Secrets.set(
          c.admin,
          c.application.name,
          {:environment, c.production.name},
          "smtp_password",
          @value
        )

      deployer = person_fixture()
      bind_role(deployer, "ehos.platform_operator")
      deployer = Scope.for_person(deployer)

      assert {:ok, [listed]} =
               Secrets.list(deployer, c.application.name, {:environment, c.production.name})

      assert listed.name == "smtp_password"
      assert listed.version == 1
      assert [%{version: 1, set_by: set_by}] = listed.versions
      assert set_by == c.admin.person.email
      refute inspect(listed) =~ @value

      assert {:error, :forbidden} =
               Secrets.delete(
                 deployer,
                 c.application.name,
                 {:environment, c.production.name},
                 "smtp_password"
               )
    end

    test "someone with neither is refused the list, and a name that is none is not told apart",
         c do
      stranger = Scope.for_person(person_fixture())

      assert {:error, :forbidden} =
               Secrets.list(stranger, c.application.name, {:environment, c.production.name})

      assert {:error, :forbidden} =
               Secrets.list(stranger, "nothing", {:environment, c.production.name})

      assert {:error, :not_found} =
               Secrets.list(c.admin, "nothing", {:environment, c.production.name})

      assert {:error, :not_found} =
               Secrets.list(c.admin, c.application.name, {:environment, "nowhere"})
    end
  end

  describe "deleting" do
    test "removes the secret in EHOS and every version in OpenBao", c do
      openbao()

      {:ok, _} =
        Secrets.set(c.admin, c.application.name, {:environment, c.production.name}, "key", @value)

      assert {:ok, %Secret{}} =
               Secrets.delete(
                 c.admin,
                 c.application.name,
                 {:environment, c.production.name},
                 "key"
               )

      path = "environments/#{c.production.name}/#{c.application.name}/key"
      assert_received {:openbao, "DELETE", "/v1/ehos/metadata/" <> ^path, _body}
      assert Repo.all(Secret) == []
      assert Repo.all(Version) == []
      assert [%{outcome: :allowed}] = events("secret.delete")
    end

    test "is refused in_use while a deployment that may be in force resolves to it, pinned or not",
         c do
      openbao()

      {:ok, %{secret: secret}} =
        Secrets.set(c.admin, c.application.name, {:environment, c.production.name}, "key", @value)

      deployment =
        Repo.insert!(%Deployment{
          application_id: c.application.id,
          environment_id: c.production.id,
          manifest_version_id:
            Repo.one!(from v in Ehos.Applications.ManifestVersion, select: v.id, limit: 1),
          image: "ghcr.io/x/y@sha256:" <> String.duplicate("a", 64),
          image_digest: "sha256:" <> String.duplicate("a", 64),
          manifest_digest: "sha256:" <> String.duplicate("b", 64),
          authority_digest: "sha256:" <> String.duplicate("c", 64),
          names: [],
          object: "x",
          state: :active,
          deployed_by_id: c.admin.person.id,
          spec: %{"secrets" => [%{"name" => "key", "path" => secret.path, "version" => 1}]}
        })

      deployment_id = deployment.id

      assert {:error, {:in_use, [^deployment_id]}} =
               Secrets.delete(
                 c.admin,
                 c.application.name,
                 {:environment, c.production.name},
                 "key"
               )

      refute_received {:openbao, "DELETE", _path, _body}
      assert [%Secret{}] = Repo.all(Secret)

      Repo.update!(Ecto.Changeset.change(deployment, state: :withdrawn))

      assert {:ok, _} =
               Secrets.delete(
                 c.admin,
                 c.application.name,
                 {:environment, c.production.name},
                 "key"
               )
    end

    test "of a secret that is none is not_found", c do
      assert {:error, :not_found} =
               Secrets.delete(
                 c.admin,
                 c.application.name,
                 {:environment, c.production.name},
                 "key"
               )
    end
  end

  describe "what the review settled (#503)" do
    test "a template with defaults is not removed until they are deleted", c do
      openbao()
      {:ok, _} = Secrets.set(c.admin, c.application.name, {:template, "sandbox"}, "key", @value)

      assert {:error, :in_use} = Templates.remove(c.admin, c.template)
      {:ok, _} = Secrets.delete(c.admin, c.application.name, {:template, "sandbox"}, "key")
      assert {:ok, _} = Templates.remove(c.admin, c.template)
    end

    test "setting a path still queued for deletion deletes its old values first", c do
      openbao()
      path = "environments/#{c.production.name}/#{c.application.name}/key"
      :ok = Secrets.queued([path])

      assert {:ok, %{version: 1}} =
               Secrets.set(
                 c.admin,
                 c.application.name,
                 {:environment, c.production.name},
                 "key",
                 @value
               )

      assert_received {:openbao, "DELETE", "/v1/ehos/metadata/" <> ^path, _body}
      assert Repo.all(Ehos.Secrets.Deletion) == []
    end

    test "a name libpq reads, or text that is not UTF-8, is refused", c do
      for {name, value} <- [{"pgpassword", @value}, {"key", <<0xFF>>}] do
        assert {:error, {:invalid, _field, _rule}} =
                 Secrets.set(
                   c.admin,
                   c.application.name,
                   {:environment, c.production.name},
                   name,
                   value
                 )
      end
    end
  end

  describe "what the second review settled (#503)" do
    test "a setting logs in to OpenBao once, though it clears a path still queued first", c do
      openbao()
      path = "environments/#{c.production.name}/#{c.application.name}/key"
      :ok = Secrets.queued([path])

      {:ok, _} =
        Secrets.set(c.admin, c.application.name, {:environment, c.production.name}, "key", @value)

      assert_received {:openbao, "DELETE", _, _}
      assert_received {:openbao, "POST", "/v1/ehos/data/" <> ^path, _}
      assert_received {:openbao, "POST", "/v1/auth/kubernetes/login", _}
      refute_received {:openbao, "POST", "/v1/auth/kubernetes/login", _}
    end

    test "a deletion is not refused while OpenBao does not answer: its path stays queued", c do
      openbao()

      {:ok, _} =
        Secrets.set(c.admin, c.application.name, {:environment, c.production.name}, "key", @value)

      Req.Test.stub(SecretStore, &Req.Test.transport_error(&1, :econnrefused))

      assert {:ok, %Secret{path: path}} =
               Secrets.delete(
                 c.admin,
                 c.application.name,
                 {:environment, c.production.name},
                 "key"
               )

      assert [%{path: ^path}] = Repo.all(Ehos.Secrets.Deletion)
    end

    test "a purge keeps the values of a path set again since it was queued", c do
      openbao()

      {:ok, %{secret: %{path: path}}} =
        Secrets.set(c.admin, c.application.name, {:environment, c.production.name}, "key", @value)

      :ok = Secrets.queued([path])

      assert Secrets.purge_pending() == []
      refute_received {:openbao, "DELETE", _, _}
      assert Repo.all(Ehos.Secrets.Deletion) == []
    end

    test "a purge stops at OpenBao's first refusal, and keeps the rest queued" do
      test = self()

      Req.Test.stub(SecretStore, fn conn ->
        case conn.method do
          "POST" ->
            Req.Test.json(conn, %{"auth" => %{"client_token" => "t"}})

          "DELETE" ->
            send(test, :deleting)
            Plug.Conn.send_resp(conn, 500, "")
        end
      end)

      :ok = Secrets.queued(["environments/a/app/one", "environments/a/app/two"])

      assert Secrets.purge_pending() == []
      assert_received :deleting
      refute_received :deleting
      assert length(Repo.all(Ehos.Secrets.Deletion)) == 2
    end

    test "a purge takes no more than a hundred paths at once, the oldest first" do
      Req.Test.stub(SecretStore, fn conn ->
        case conn.method do
          "POST" -> Req.Test.json(conn, %{"auth" => %{"client_token" => "t"}})
          "DELETE" -> Plug.Conn.send_resp(conn, 204, "")
        end
      end)

      :ok = Secrets.queued(for i <- 1..101, do: "environments/a/app/key#{i}")

      assert length(Secrets.purge_pending()) == 100
      assert length(Repo.all(Ehos.Secrets.Deletion)) == 1
      assert length(Secrets.purge_pending()) == 1
    end

    test "a list shows each secret's ten newest versions, and keeps no more rows than OpenBao's 1000",
         c do
      openbao()
      where = {:environment, c.production.name}

      for _ <- 1..12,
          do: {:ok, _} = Secrets.set(c.admin, c.application.name, where, "key", @value)

      assert {:ok, [%{version: 12, versions: versions}]} =
               Secrets.list(c.admin, c.application.name, where)

      assert Enum.map(versions, & &1.version) == Enum.to_list(12..3//-1)

      # OpenBao numbers the next version 1012: the twelfth and those before it are gone there.
      Req.Test.stub(SecretStore, fn conn ->
        case conn.request_path do
          "/v1/auth/kubernetes/login" ->
            Req.Test.json(conn, %{"auth" => %{"client_token" => "t"}})

          _path ->
            Req.Test.json(conn, %{"data" => %{"version" => 1012}})
        end
      end)

      {:ok, _} = Secrets.set(c.admin, c.application.name, where, "key", @value)

      assert Repo.all(from v in Version, select: v.version, order_by: v.version) == [1012]
    end
  end
end
