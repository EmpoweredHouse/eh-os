defmodule Ehos.SecretsTest do
  # The secrets people supply for an application (D-99, D-103, #503): who may set, list and delete
  # them, what OpenBao is asked, and what EHOS and its audit record keep, which is never a value
  # (FM-24).
  use Ehos.DataCase, async: true, group: :office_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.MigrationsFixtures
  import Ehos.OpenBao
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments.Templates
  alias Ehos.{RateLimits, Secrets}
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

  defp events(action),
    do: Repo.all(from e in Event, where: e.action == ^action, order_by: e.occurred_at)

  # An active deployment of the application in production, given the secret at `path` unpinned.
  defp in_force(c, path) do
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
      spec: %{
        "secrets" => [%{"name" => "key", "path" => path, "version" => 1, "pinned" => false}]
      }
    })
  end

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
    # #1249: moving the deployments is Ehos.Deployments'; Ehos.Secrets sets alone. The deployment
    # is one that Ehos.Deployments.set_secret/5 moves, as the last assertion shows.
    test "a setting through Ehos.Secrets alone moves no deployment given the secret unpinned",
         c do
      stub_openbao()
      where = {:environment, c.production.name}
      {:ok, %{secret: secret}} = Secrets.set(c.admin, c.application.name, where, "key", @value)
      in_force(c, secret.path)

      assert {:ok, %{version: 2} = set} =
               Secrets.set(c.admin, c.application.name, where, "key", @value)

      assert map_size(set) == 2
      assert events("deployment.rotate") == []

      assert {:ok, %{rotated: [_moved]}} =
               Deployments.set_secret(c.admin, c.application.name, where, "key", @value)
    end

    test "writes a new version to OpenBao at the environment's path, and keeps no value", c do
      stub_openbao()

      assert {:ok, %{version: 1}} =
               Deployments.set_secret(
                 c.admin,
                 c.application.name,
                 {:environment, c.production.name},
                 "smtp_password",
                 @value
               )

      path = "environments/#{c.production.name}/#{c.application.name}/smtp_password"
      assert_received {:openbao, :write, ^path, @value}

      # Rotation is a new version; each is recorded with who set it.
      assert {:ok, %{version: 2}} =
               Deployments.set_secret(
                 c.admin,
                 c.application.name,
                 {:environment, c.production.name},
                 "smtp_password",
                 "another"
               )

      assert [%Secret{current_version: 2, path: ^path}] = Repo.all(Secret)
      assert Repo.all(from v in Version, order_by: v.version, select: v.version) == [1, 2]

      # FM-24: no row anywhere holds the value.
      for event <- events("secret.set") do
        refute inspect(event) =~ @value
        assert event.outcome == :allowed
        assert event.details["name"] == "smtp_password"
      end

      assert [%{details: %{"version" => 1}}, %{details: %{"version" => 2}}] = events("secret.set")
    end

    test "as a template's default, at the template's path", c do
      stub_openbao()

      assert {:ok, %{version: 1, secret: secret}} =
               Deployments.set_secret(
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
      stub_openbao()

      {:ok, _} =
        Deployments.set_secret(
          c.admin,
          c.application.name,
          {:environment, c.production.name},
          "smtp_password",
          "prod"
        )

      {:ok, _} =
        Deployments.set_secret(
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
      stub_openbao_unasked()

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
                 Deployments.set_secret(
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
      stub_openbao_unasked()

      for value <- ["", String.duplicate("a", 65_537), 42, nil] do
        assert {:error, {:invalid, "value", _rule}} =
                 Deployments.set_secret(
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
      stub_openbao_unavailable()

      assert Deployments.set_secret(
               c.admin,
               c.application.name,
               {:environment, c.production.name},
               "key",
               @value
             ) == {:error, :secrets_unavailable}

      assert Repo.all(Secret) == []
      assert [%{outcome: :refused, reason: "secrets_unavailable"}] = events("secret.set")
    end

    @tag evidence: "#1593"
    test "is refused as an upgrade in progress, not as OpenBao, once a newer release migrated",
         c do
      apply_unknown_migration()

      assert_raise Ehos.Audit.NewerDatabase, fn ->
        Secrets.set_guarded(
          c.admin,
          c.application.name,
          {:environment, c.production.name},
          "key",
          @value
        )
      end

      assert Repo.all(Secret) == []
    end

    # D-98, #654: as a name that is none, so naming one tells nothing of whether it exists.
    test "is refused in an ephemeral environment of another application, as for a name that is none",
         c do
      stub_openbao()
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

      assert Deployments.set_secret(
               c.admin,
               c.application.name,
               {:environment, theirs.name},
               "key",
               @value
             ) == {:error, :not_found}
    end
  end

  describe "who may (D-103)" do
    test "an application's administrator sets its secrets; a deployer, or the platform's operator, may not",
         c do
      stub_openbao()
      at_app = {:application, c.application.id}

      manager = person_with("ehos.application_administrator", at_app)

      assert {:ok, _} =
               Deployments.set_secret(
                 manager,
                 c.application.name,
                 {:environment, c.production.name},
                 "key",
                 @value
               )

      assert {:ok, _} =
               Deployments.set_secret(
                 manager,
                 c.application.name,
                 {:template, "sandbox"},
                 "key",
                 @value
               )

      operator = person_with("ehos.platform_operator", :platform)

      assert Deployments.set_secret(
               operator,
               c.application.name,
               {:environment, c.production.name},
               "key",
               @value
             ) == {:error, :forbidden}

      assert [%{outcome: :refused, reason: "missing_capability"} | _] =
               events("secret.set") |> Enum.filter(&(&1.outcome == :refused))
    end

    test "bound at one environment, it sets that environment's alone, and no template default",
         c do
      stub_openbao()

      manager =
        person_with(
          "ehos.application_administrator",
          {:application, c.application.id, c.staging.id}
        )

      assert {:ok, _} =
               Deployments.set_secret(
                 manager,
                 c.application.name,
                 {:environment, c.staging.name},
                 "key",
                 @value
               )

      assert Deployments.set_secret(
               manager,
               c.application.name,
               {:environment, c.production.name},
               "key",
               @value
             ) == {:error, :forbidden}

      assert Deployments.set_secret(
               manager,
               c.application.name,
               {:template, "sandbox"},
               "key",
               @value
             ) == {:error, :forbidden}
    end

    test "a deployer lists the names and versions, never a value, and may not set or delete", c do
      stub_openbao()

      {:ok, _} =
        Deployments.set_secret(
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

      assert Deployments.delete_secret(
               deployer,
               c.application.name,
               {:environment, c.production.name},
               "smtp_password"
             ) == {:error, :forbidden}
    end

    test "someone with neither is refused the list, and a name that is none is not told apart",
         c do
      stranger = Scope.for_person(person_fixture())

      assert Secrets.list(stranger, c.application.name, {:environment, c.production.name}) ==
               {:error, :forbidden}

      assert Secrets.list(stranger, "nothing", {:environment, c.production.name}) ==
               {:error, :forbidden}

      assert Secrets.list(c.admin, "nothing", {:environment, c.production.name}) ==
               {:error, :not_found}

      assert Secrets.list(c.admin, c.application.name, {:environment, "nowhere"}) ==
               {:error, :not_found}
    end

    # D-145: someone looping on what they may not read or change is refused, unrecorded past the
    # bound.
    test "does not record a refused read or change past the bound of the person refused", c do
      stranger = person_fixture()
      read = "secret.read_refused:principal:#{stranger.id}"
      set = "secret.set_refused:principal:#{stranger.id}"
      RateLimits.stub_hits(%{read => {:deny, 0}, set => {:deny, 0}})
      as_stranger = Scope.for_person(stranger)
      where = {:environment, c.production.name}

      assert Secrets.list(as_stranger, c.application.name, where) == {:error, :forbidden}
      assert Secrets.list(as_stranger, "nothing", where) == {:error, :forbidden}

      assert Secrets.set(as_stranger, c.application.name, where, "key", @value) ==
               {:error, :forbidden}

      assert_received {:hit, ^read, 60_000, 60, 1}
      assert_received {:hit, ^set, 60_000, 60, 1}
      assert events("secret.read") == []
      assert events("secret.set") == []
    end

    @tag evidence: "FM-21"
    test "does not record a setting or a deletion refused to a person who may make it, past their bound",
         c do
      stub_openbao_unasked()
      set = "secret.set_refused_in_decision:principal:#{c.admin.person.id}"
      delete = "secret.delete_refused_in_decision:principal:#{c.admin.person.id}"
      RateLimits.stub_hits(%{set => {:deny, 0}, delete => {:deny, 0}})
      where = {:environment, c.production.name}

      assert {:error, {:invalid, "name", _rule}} =
               Secrets.set(c.admin, c.application.name, where, "a-b", @value)

      assert Secrets.delete(c.admin, c.application.name, where, "key", fn _path -> [] end) ==
               {:error, :not_found}

      assert_received {:hit, ^set, 60_000, 60, 1}
      assert_received {:hit, ^delete, 60_000, 60, 1}
      assert events("secret.set") == []
      assert events("secret.delete") == []
    end

    @tag evidence: "FM-21"
    test "does not record a setting refused in its decision past the person's bound", c do
      stub_openbao_unavailable()
      set = "secret.set_refused_in_decision:principal:#{c.admin.person.id}"
      RateLimits.stub_hits(%{set => {:deny, 0}})
      where = {:environment, c.production.name}

      assert Secrets.set(c.admin, c.application.name, where, "key", @value) ==
               {:error, :secrets_unavailable}

      assert_received {:hit, ^set, 60_000, 60, 1}
      assert events("secret.set") == []
    end
  end

  describe "deleting" do
    test "removes the secret in EHOS and every version in OpenBao", c do
      stub_openbao()

      {:ok, _} =
        Deployments.set_secret(
          c.admin,
          c.application.name,
          {:environment, c.production.name},
          "key",
          @value
        )

      assert {:ok, %Secret{}} =
               Deployments.delete_secret(
                 c.admin,
                 c.application.name,
                 {:environment, c.production.name},
                 "key"
               )

      path = "environments/#{c.production.name}/#{c.application.name}/key"
      assert_received {:openbao, :delete, ^path}
      assert Repo.all(Secret) == []
      assert Repo.all(Version) == []
      assert [%{outcome: :allowed}] = events("secret.delete")
    end

    test "is refused in_use while a deployment that may be in force resolves to it, pinned or not",
         c do
      stub_openbao()

      {:ok, %{secret: secret}} =
        Deployments.set_secret(
          c.admin,
          c.application.name,
          {:environment, c.production.name},
          "key",
          @value
        )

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

      assert Deployments.delete_secret(
               c.admin,
               c.application.name,
               {:environment, c.production.name},
               "key"
             ) == {:error, {:in_use, [deployment_id]}}

      refute_received {:openbao, :delete, _path}
      assert [%Secret{}] = Repo.all(Secret)

      Repo.update!(Ecto.Changeset.change(deployment, state: :withdrawn))

      assert {:ok, _} =
               Deployments.delete_secret(
                 c.admin,
                 c.application.name,
                 {:environment, c.production.name},
                 "key"
               )
    end

    # #1249: the check is given by Ehos.Deployments; Ehos.Secrets asks it inside the deletion's
    # transaction, under the path's lock, and refuses on what it answers.
    test "a deletion asks the check it is given, inside the deletion, and refuses on its answer",
         c do
      stub_openbao()
      where = {:environment, c.production.name}
      {:ok, _} = Secrets.set(c.admin, c.application.name, where, "key", @value)
      test = self()
      id = Ecto.UUID.generate()

      using = fn path ->
        send(test, {:asked, path, Repo.in_transaction?()})
        [id]
      end

      assert Secrets.delete(c.admin, c.application.name, where, "key", using) ==
               {:error, {:in_use, [id]}}

      path = "environments/#{c.production.name}/#{c.application.name}/key"
      assert_received {:asked, ^path, true}
      refute_received {:openbao, :delete, _path}
      assert [%Secret{}] = Repo.all(Secret)

      assert {:ok, %Secret{}} =
               Secrets.delete(c.admin, c.application.name, where, "key", fn _path -> [] end)
    end

    # #1318: the refusal names what the check found under the lock, which it asks once: a
    # deployment that leaves the states in force after it is still named.
    test "a deletion refused in_use names the deployments its check found under the lock", c do
      stub_openbao()
      where = {:environment, c.production.name}
      {:ok, _} = Secrets.set(c.admin, c.application.name, where, "key", @value)
      test = self()
      id = Ecto.UUID.generate()
      answers = start_supervised!({Agent, fn -> [[id], []] end})

      using = fn _path ->
        send(test, :asked)
        Agent.get_and_update(answers, fn [answer | rest] -> {answer, rest} end)
      end

      assert Secrets.delete(c.admin, c.application.name, where, "key", using) ==
               {:error, {:in_use, [id]}}

      assert_received :asked
      refute_received :asked

      path = "environments/#{c.production.name}/#{c.application.name}/key"

      assert [%{reason: "in_use", details: %{"path" => ^path}}] =
               Enum.filter(events("secret.delete"), &(&1.outcome == :refused))
    end

    test "of a secret that is none is not_found", c do
      assert Deployments.delete_secret(
               c.admin,
               c.application.name,
               {:environment, c.production.name},
               "key"
             ) == {:error, :not_found}
    end
  end

  describe "what the review settled (#503)" do
    test "a template with defaults is not removed until they are deleted", c do
      stub_openbao()

      {:ok, _} =
        Deployments.set_secret(c.admin, c.application.name, {:template, "sandbox"}, "key", @value)

      assert Secrets.remove_template(c.admin, c.template) == {:error, :in_use}

      {:ok, _} =
        Deployments.delete_secret(c.admin, c.application.name, {:template, "sandbox"}, "key")

      assert {:ok, _} = Secrets.remove_template(c.admin, c.template)
    end

    test "setting a path still queued for deletion deletes its old values first", c do
      stub_openbao()
      path = "environments/#{c.production.name}/#{c.application.name}/key"
      :ok = Secrets.queued([path])

      assert {:ok, %{version: 1}} =
               Deployments.set_secret(
                 c.admin,
                 c.application.name,
                 {:environment, c.production.name},
                 "key",
                 @value
               )

      assert_received {:openbao, :delete, ^path}
      assert Repo.all(Ehos.Secrets.Deletion) == []
    end

    test "a name libpq reads, or text that is not UTF-8, is refused", c do
      for {name, value} <- [{"pgpassword", @value}, {"key", <<0xFF>>}] do
        assert {:error, {:invalid, _field, _rule}} =
                 Deployments.set_secret(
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
      stub_openbao()
      path = "environments/#{c.production.name}/#{c.application.name}/key"
      :ok = Secrets.queued([path])

      {:ok, _} =
        Deployments.set_secret(
          c.admin,
          c.application.name,
          {:environment, c.production.name},
          "key",
          @value
        )

      assert_received {:openbao, :delete, ^path}
      assert_received {:openbao, :write, ^path, @value}
      assert_received {:openbao, :session}
      refute_received {:openbao, :session}
    end

    test "a deletion is not refused while OpenBao does not answer: its path stays queued", c do
      stub_openbao()

      {:ok, _} =
        Deployments.set_secret(
          c.admin,
          c.application.name,
          {:environment, c.production.name},
          "key",
          @value
        )

      stub_openbao_unavailable()

      assert {:ok, %Secret{path: path}} =
               Deployments.delete_secret(
                 c.admin,
                 c.application.name,
                 {:environment, c.production.name},
                 "key"
               )

      assert [%{path: ^path}] = Repo.all(Ehos.Secrets.Deletion)
    end

    test "a purge keeps the values of a path set again since it was queued", c do
      stub_openbao()

      {:ok, %{secret: %{path: path}}} =
        Deployments.set_secret(
          c.admin,
          c.application.name,
          {:environment, c.production.name},
          "key",
          @value
        )

      :ok = Secrets.queued([path])

      assert Secrets.purge_pending() == []
      refute_received {:openbao, :delete, _path}
      assert Repo.all(Ehos.Secrets.Deletion) == []
    end

    test "a purge stops at OpenBao's first refusal, and keeps the rest queued" do
      stub_openbao()
      mock_delete_refused()

      :ok = Secrets.queued(["environments/a/app/one", "environments/a/app/two"])

      assert Secrets.purge_pending() == []
      assert_received :deleting
      refute_received :deleting
      assert length(Repo.all(Ehos.Secrets.Deletion)) == 2
    end

    test "a purge takes no more than a hundred paths at once, the oldest first" do
      stub_openbao()

      :ok = Secrets.queued(for i <- 1..101, do: "environments/a/app/key#{i}")

      assert length(Secrets.purge_pending()) == 100
      assert length(Repo.all(Ehos.Secrets.Deletion)) == 1
      assert length(Secrets.purge_pending()) == 1
    end

    test "a list shows each secret's ten newest versions, and keeps no more rows than OpenBao's 1000",
         c do
      stub_openbao()
      where = {:environment, c.production.name}

      for _ <- 1..12,
          do: {:ok, _} = Deployments.set_secret(c.admin, c.application.name, where, "key", @value)

      assert {:ok, [%{version: 12, versions: versions}]} =
               Secrets.list(c.admin, c.application.name, where)

      assert Enum.map(versions, & &1.version) == Enum.to_list(12..3//-1)

      # OpenBao numbers the next version 1012: the twelfth and those before it are gone there.
      mock_write_version(1012)

      {:ok, _} = Deployments.set_secret(c.admin, c.application.name, where, "key", @value)

      assert Repo.all(from v in Version, select: v.version, order_by: v.version) == [1012]
    end
  end

  # OpenBao refuses each deletion, and tells the test of it.
  defp mock_delete_refused do
    test = self()

    expect(Ehos.Cluster.SecretStoreMock, :delete, fn _session, _path ->
      send(test, :deleting)
      {:error, :unavailable}
    end)
  end

  # OpenBao numbers the next version `version`.
  defp mock_write_version(version),
    do:
      expect(Ehos.Cluster.SecretStoreMock, :write, fn _session, _path, _value ->
        {:ok, version}
      end)
end
