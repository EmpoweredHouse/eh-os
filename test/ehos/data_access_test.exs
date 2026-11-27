defmodule Ehos.DataAccessTest do
  # Not async: the watch is a process of its own that calls the cluster's mock and the database,
  # so the mocks are global and the sandbox shared.
  use Ehos.DataCase, async: false

  @public_key Ehos.DataAccessFixtures.session_key().public_key

  import Ehos.AccountsFixtures, only: [person_fixture: 0]
  import Ehos.AuthorityFixtures, only: [bind_role: 3, environment_fixture: 1]
  import Ehos.ResourcesFixtures, only: [resource_fixture: 1]

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Audit.Event
  alias Ehos.DataAccess
  alias Ehos.DataAccess.{ClusterMock, Session, Watch}
  alias Ehos.{Principals, RateLimits, Repo}
  alias Ehos.Resources.Binding
  alias Ehos.RoleBindings

  setup do
    Hammox.set_mox_global()
    Hammox.stub(ClusterMock, :list_sessions, fn -> {:ok, []} end)
    # A watch that sends nothing: each test sends the watch what the operator would report.
    Hammox.stub(ClusterMock, :watch_sessions, fn _receiver ->
      {:ok, spawn_link(fn -> Process.sleep(:infinity) end)}
    end)

    Hammox.stub(ClusterMock, :end_session, fn _name, _at -> :ok end)
    Hammox.stub(ClusterMock, :delete_session, fn _name -> :ok end)

    watch = :"watch_#{System.unique_integer([:positive])}"
    start_supervised!({Watch, name: watch, wait: 300, interval: 60_000})

    application = Repo.insert!(%Application{name: "ledger#{System.unique_integer([:positive])}"})
    staging = environment_fixture(%{type: "ephemeral"})
    production = environment_fixture(%{type: "production"})
    resource = resource_fixture(serves: nil)

    for environment <- [staging, production], do: used_binding(application, environment, resource)

    %{
      watch: watch,
      application: application,
      staging: staging,
      production: production,
      resource: resource
    }
  end

  describe "opening a session" do
    @tag evidence: "FM-16"
    test "gives a person bound to read the application a session once its role is applied, and records it",
         c do
      person = person_fixture()
      bind_role(person, "ehos.data_reader", {:application, c.application.id})
      test = self()
      mock_create_session(c.watch, :applied, test)

      assert {:ok, %Session{} = session} = open(c, person, c.staging)

      assert Session.state(session) == :open
      assert session.level == :read
      assert session.person_id == person.id
      assert session.resource_id == c.resource.id
      assert session.role =~ ~r/\Aehos_s_[a-z0-9]{20}\z/
      assert DateTime.diff(session.expires_at, session.opened_at) == 3_600

      assert_received {:created, name, spec}
      assert name == Session.object_name(session)

      assert spec == %{
               "application" => c.application.name,
               "environment" => c.staging.name,
               "level" => "read",
               "role" => session.role,
               "verifier" => verifier(),
               "publicKey" => @public_key,
               "end" => session.expires_at |> DateTime.truncate(:second) |> DateTime.to_iso8601()
             }

      assert [%Event{outcome: :allowed, capability: "ehos.data.read"} = event] =
               events("data.session.open")

      assert event.details["role"] == session.role
      refute inspect(event.details) =~ "SCRAM"
    end

    test "is refused to an agent, recorded, and writes no object", c do
      agent = Repo.insert!(%Ehos.Authority.Principal{kind: :agent})
      mock_create_session(c.watch, :applied, self())

      assert DataAccess.open(
               %Scope{person: agent, via: :api},
               c.application.name,
               c.staging.name,
               request(),
               watch: c.watch
             ) ==
               {:error, :not_a_person}

      refute_received {:created, _name, _spec}
      assert [%Event{outcome: :refused, reason: "not_a_person"}] = events("data.session.open")
    end

    @tag evidence: "FM-21"
    test "is refused without the capability there, recorded, and writes no object", c do
      person = person_fixture()
      bind_role(person, "ehos.data_reader", {:application, c.application.id, c.staging.id})
      mock_create_session(c.watch, :applied, self())

      other = environment_fixture(%{type: "ephemeral"})
      used_binding(c.application, other, c.resource)

      assert open(c, person, other) == {:error, :forbidden}
      assert open(c, person, c.staging, %{"level" => "write"}) == {:error, :forbidden}

      refute_received {:created, _name, _spec}

      assert [%Event{outcome: :refused}, %Event{outcome: :refused, capability: "ehos.data.write"}] =
               events("data.session.open")
    end

    @tag evidence: "P-6"
    test "in production, only from a binding at that application × environment", c do
      reader = person_fixture()
      bind_role(reader, "ehos.data_reader", :platform)
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator", :platform)
      named = person_fixture()
      bind_role(named, "ehos.data_reader", {:application, c.application.id, c.production.id})
      mock_create_session(c.watch, :applied, self())

      assert open(c, reader, c.production) == {:error, :forbidden}
      assert open(c, administrator, c.production) == {:error, :forbidden}
      assert {:ok, %Session{}} = open(c, reader, c.staging)
      assert {:ok, %Session{}} = open(c, named, c.production)
    end

    @tag evidence: "D-203"
    test "in production, never from a wider role bound there, which still opens one elsewhere",
         c do
      mock_create_session(c.watch, :applied, self())

      for role <- ["ehos.administrator", "ehos.application_administrator"] do
        person = person_fixture()
        bind_role(person, role, {:application, c.application.id, c.production.id})
        bind_role(person, role, {:application, c.application.id, c.staging.id})

        assert open(c, person, c.production) == {:error, :forbidden}, role
        assert {:ok, %Session{}} = open(c, person, c.staging)
      end
    end

    @tag evidence: "D-203"
    test "in production, never from a data role's role binding past its end or with none", c do
      ended = person_fixture()
      unended = person_fixture()

      for {person, expires_at, reason} <- [
            {ended, DateTime.utc_now(:second), "Check the invoices of ticket 4711"},
            {unended, nil, nil}
          ] do
        Repo.insert!(%Ehos.Authority.RoleBinding{
          principal_id: person.id,
          role: "ehos.data_reader",
          application_id: c.application.id,
          environment_id: c.production.id,
          expires_at: expires_at,
          reason: reason
        })
      end

      assert open(c, ended, c.production) == {:error, :forbidden}
      assert open(c, unended, c.production) == {:error, :forbidden}
    end

    test "in production, an agent holds by name only where its owner holds by name too", c do
      owner = person_fixture()
      bind_role(owner, "ehos.data_reader", {:application, c.application.id})

      {:ok, agent} =
        Ehos.Agents.create_agent(
          Scope.for_person(owner),
          "agent-#{System.unique_integer([:positive])}"
        )

      at = {:application, c.application.id, c.production.id}
      bind_role(agent, "ehos.data_reader", at)

      refute Ehos.Authority.allowed_by_name?(agent, "ehos.data.read", at)

      bind_role(owner, "ehos.data_reader", at)
      assert Ehos.Authority.allowed_by_name?(agent, "ehos.data.read", at)
    end

    test "to write, from ehos.data_writer at the application × environment", c do
      writer = person_fixture()
      bind_role(writer, "ehos.data_writer", {:application, c.application.id, c.staging.id})
      mock_create_session(c.watch, :applied, self())

      assert {:ok, %Session{level: :write}} = open(c, writer, c.staging, %{"level" => "write"})
      assert_received {:created, _name, %{"level" => "write"}}
    end

    test "refuses anything but a verifier, whole, and asks the cluster nothing", c do
      person = reader(c)
      mock_create_session(c.watch, :applied, self())
      [salted, keys] = String.split(verifier(), "$", parts: 3) |> tl()

      for value <- [
            "a password",
            verifier() <> "\n",
            "SCRAM-SHA-256$" <> salted <> "$" <> String.replace(keys, "=", ""),
            nil
          ] do
        assert {:error, {:invalid, "verifier", _rule}} =
                 open(c, person, c.staging, %{"verifier" => value})
      end

      assert {:error, {:invalid, "ttl", _rule}} = open(c, person, c.staging, %{"ttl" => 30_000})

      # D-179: a P-256 SubjectPublicKeyInfo and nothing else.
      ed25519 = :public_key.generate_key({:namedCurve, :ed25519})
      {:ECPrivateKey, _, _, ed_params, ed_point, _} = ed25519

      {:SubjectPublicKeyInfo, ed_der, _} =
        :public_key.pem_entry_encode(:SubjectPublicKeyInfo, {{:ECPoint, ed_point}, ed_params})

      for value <- ["not base64!", "cHVibGlj", Base.encode64(ed_der), 42, nil] do
        assert {:error, {:invalid, "publicKey", _rule}} =
                 open(c, person, c.staging, %{"publicKey" => value})
      end

      assert {:error, {:invalid, "level", _rule}} =
               open(c, person, c.staging, %{"level" => "ddl"})

      refute_received {:created, _name, _spec}
      assert Repo.aggregate(Session, :count) == 0
    end

    test "tells a level that is not one only to whoever may open there", c do
      stranger = person_fixture()
      bind_role(stranger, "ehos.member", :platform)

      assert open(c, stranger, c.staging, %{"level" => "ddl"}) == {:error, :forbidden}

      assert {:error, {:invalid, "level", _rule}} =
               open(c, reader(c), c.staging, %{"level" => "ddl"})
    end

    test "records a name that is not, for whoever may open somewhere", c do
      assert open(c, reader(c), %{name: "nowhere"}) == {:error, :not_found}
      assert [%Event{outcome: :refused, reason: "not_found"}] = events("data.session.open")
    end

    test "keeps one open session per person on an application × environment", c do
      person = reader(c)
      mock_create_session(c.watch, :applied, self())

      assert {:ok, %Session{}} = open(c, person, c.staging)
      assert open(c, person, c.staging) == {:error, :already_open}

      bind_role(person, "ehos.data_reader", {:application, c.application.id, c.production.id})
      assert {:ok, %Session{}} = open(c, person, c.production)
    end

    test "opens at most 10 sessions a person in an hour, whatever became of them", c do
      person = reader(c)
      mock_create_session(c.watch, :applied, self())

      for _n <- 1..DataAccess.per_hour(),
          do: insert_session(c, person, ended_at: DateTime.utc_now(), end_reason: :not_applied)

      assert open(c, person, c.staging) == {:error, :too_many_sessions}
    end

    test "refuses a session past its instance's share, counting each until its object is gone",
         c do
      share_of(c.resource, 2 * DataAccess.connections_per_session())
      mock_create_session(c.watch, :applied, self())

      ended =
        insert_session(c, person_fixture(), ended_at: DateTime.utc_now(), end_reason: :ended)

      assert {:ok, %Session{}} = open(c, reader(c), c.staging)
      assert open(c, reader(c), c.staging) == {:error, :instance_full}

      Repo.update!(Ecto.Changeset.change(ended, gone_at: DateTime.utc_now()))
      assert {:ok, %Session{}} = open(c, reader(c), c.staging)
    end

    test "is refused where the application has no database", c do
      bare = environment_fixture(%{type: "ephemeral"})
      person = person_fixture()
      bind_role(person, "ehos.data_reader", {:application, c.application.id})
      mock_create_session(c.watch, :applied, self())

      assert open(c, person, bare) == {:error, :no_database}
      refute_received {:created, _name, _spec}
    end

    # D-170: EHOS opens no data session on a database outside the installation.
    @tag evidence: "D-170"
    test "is refused, recorded, where the database is outside the installation", c do
      outside = environment_fixture(%{type: "ephemeral"})
      used_binding(c.application, outside, resource_fixture(serves: nil, provider: "external"))
      person = person_fixture()
      bind_role(person, "ehos.data_reader", {:application, c.application.id})
      mock_create_session(c.watch, :applied, self())

      assert open(c, person, outside) == {:error, :outside_installation}
      refute_received {:created, _name, _spec}
      assert Repo.all(Session) == []

      assert [%Event{outcome: :refused, reason: "outside_installation"}] =
               events("data.session.open")
    end

    # #1817: an instance the chart no longer lists keeps the pg_hba it last had.
    test "is refused, recorded, where the chart no longer lists the instance", c do
      unlisted = environment_fixture(%{type: "ephemeral"})
      used_binding(c.application, unlisted, resource_fixture(serves: nil, listed: false))
      person = person_fixture()
      bind_role(person, "ehos.data_reader", {:application, c.application.id})
      mock_create_session(c.watch, :applied, self())

      assert open(c, person, unlisted) == {:error, :not_listed}
      refute_received {:created, _name, _spec}
      assert Repo.all(Session) == []

      assert [%Event{outcome: :refused, reason: "not_listed", capability: "ehos.data.read"}] =
               events("data.session.open")
    end

    @tag capture_log: true
    test "ends a session whose object the cluster does not take, and records why", c do
      person = reader(c)
      Hammox.expect(ClusterMock, :create_session, fn _name, _spec -> {:error, :timeout} end)

      test = self()

      Hammox.expect(ClusterMock, :end_session, fn name, _at ->
        send(test, {:ended, name})
        :ok
      end)

      assert open(c, person, c.staging) == {:error, :cluster_refused}
      assert [%Session{end_reason: :refused, verifier: nil}] = Repo.all(Session)
      # A create that timed out may have stored the object all the same: its end is moved.
      assert_received {:ended, _name}
      assert [%Event{outcome: :allowed}] = events("data.session.open")
      assert [%Event{outcome: :allowed} = ended] = events("data.session.end")
      assert ended.details["cluster"] =~ "in time"
    end

    test "moves the end of an object written after its session was ended", c do
      person = reader(c)
      test = self()

      Hammox.stub(ClusterMock, :create_session, fn _name, _spec ->
        Repo.update_all(Session,
          set: [ended_at: DateTime.utc_now(), end_reason: :deployment, verifier: nil]
        )

        :ok
      end)

      Hammox.expect(ClusterMock, :end_session, fn name, _at ->
        send(test, {:ended, name})
        :ok
      end)

      assert open(c, person, c.staging) == {:error, :already_ended}
      assert_received {:ended, _name}
    end

    test "ends a session whose role is not applied in time, and records why", c do
      person = reader(c)
      test = self()
      mock_create_session(c.watch, :silent, test)

      Hammox.expect(ClusterMock, :end_session, fn name, at ->
        send(test, {:ended, name, at})
        :ok
      end)

      assert open(c, person, c.staging) == {:error, :not_applied}

      assert [%Session{end_reason: :not_applied, verifier: nil} = session] = Repo.all(Session)
      assert_received {:ended, name, _at}
      assert name == Session.object_name(session)
      assert [%Event{outcome: :allowed} = event] = events("data.session.end")
      assert event.details["reason"] == "not_applied"
    end

    test "ends a session the operator ends before its role is applied", c do
      person = reader(c)
      mock_create_session(c.watch, :refused, self())

      assert {:error, {:session_refused, "There is no deployment."}} = open(c, person, c.staging)
      assert [%Session{end_reason: :refused}] = Repo.all(Session)
    end

    test "writes an end asked at the ceiling a little inside it, for the API server's clock", c do
      person = reader(c)
      mock_create_session(c.watch, :applied, self())

      assert {:ok, session} = open(c, person, c.staging, %{"ttl" => DataAccess.max_ttl()})
      assert DateTime.diff(session.expires_at, session.opened_at) < DataAccess.max_ttl()
    end

    test "records a refusal a person repeats only within the record's bound", c do
      person = reader(c)
      mock_create_session(c.watch, :applied, self())
      assert {:ok, %Session{}} = open(c, person, c.staging)

      Hammox.stub(Ehos.RateLimitMock, :hit, fn _key, _window, _limit, _n -> {:deny, 1_000} end)

      assert open(c, person, c.staging) == {:error, :already_open}
      assert [%Event{outcome: :allowed}] = events("data.session.open")
    end

    @tag evidence: "FM-21"
    test "does not record a missing capability past the person's bound, and still records their refusal in its decision",
         c do
      person = reader(c)
      missing = "data.session.open_refused:principal:#{person.id}"
      RateLimits.stub_hits(%{missing => {:deny, 0}})

      assert open(c, person, c.staging, %{"level" => "write"}) == {:error, :forbidden}

      assert {:error, {:invalid, "verifier", _rule}} =
               open(c, person, c.staging, %{"verifier" => "a password"})

      assert_received {:hit, ^missing, 60_000, 60, 1}
      assert [%Event{outcome: :refused, reason: "invalid"}] = events("data.session.open")
    end

    @tag evidence: "FM-21"
    test "counts a name that is not, for whoever may open somewhere, as a refusal in its decision, and an agent as a missing capability",
         c do
      person = reader(c)
      agent = Repo.insert!(%Ehos.Authority.Principal{kind: :agent})
      in_decision = "data.session.open_refused_in_decision:principal:#{person.id}"
      missing = "data.session.open_refused:principal:#{agent.id}"
      RateLimits.stub_hits(%{in_decision => {:deny, 0}, missing => {:deny, 0}})

      assert open(c, person, %{name: "nowhere"}) == {:error, :not_found}

      assert DataAccess.open(
               %Scope{person: agent, via: :api},
               c.application.name,
               c.staging.name,
               request(),
               watch: c.watch
             ) == {:error, :not_a_person}

      assert_received {:hit, ^in_decision, 60_000, 60, 1}
      assert_received {:hit, ^missing, 60_000, 60, 1}
      assert events("data.session.open") == []
    end

    @tag evidence: "FM-21"
    test "does not record a refusal in its decision past the person's bound, and still records their missing capability",
         c do
      person = reader(c)
      mock_create_session(c.watch, :applied, self())
      assert {:ok, %Session{}} = open(c, person, c.staging)
      in_decision = "data.session.open_refused_in_decision:principal:#{person.id}"
      RateLimits.stub_hits(%{in_decision => {:deny, 0}})

      assert {:error, {:invalid, "verifier", _rule}} =
               open(c, person, c.staging, %{"verifier" => "a password"})

      assert open(c, person, c.staging) == {:error, :already_open}
      assert open(c, person, c.staging, %{"level" => "write"}) == {:error, :forbidden}

      assert_received {:hit, ^in_decision, 60_000, 60, 1}

      assert [
               %Event{outcome: :allowed},
               %Event{outcome: :refused, reason: "missing_capability"}
             ] = events("data.session.open")
    end
  end

  describe "ending a session" do
    test "ends it now for its person: the row, the verifier, the object's end, the record", c do
      person = reader(c)
      session = insert_session(c, person)
      test = self()

      Hammox.expect(ClusterMock, :end_session, fn name, at ->
        send(test, {:ended, name, at})
        :ok
      end)

      assert {:ok, %Session{end_reason: :ended, verifier: nil} = ended} =
               DataAccess.end_session(Scope.api(person), session.id)

      assert ended.ended_by_id == person.id
      assert_received {:ended, name, at}
      assert name == Session.object_name(session)
      assert DateTime.compare(at, session.expires_at) == :lt
      assert [%Event{outcome: :allowed}] = events("data.session.end")

      assert DataAccess.end_session(Scope.api(person), session.id) == {:error, :already_ended}
    end

    test "for whoever manages role bindings there, and for no one else", c do
      session = insert_session(c, reader(c))
      manager = person_fixture()
      bind_role(manager, "ehos.application_administrator", {:application, c.application.id})
      stranger = person_fixture()
      bind_role(stranger, "ehos.data_reader", {:application, c.application.id})

      assert DataAccess.end_session(Scope.api(stranger), session.id) == {:error, :forbidden}
      assert {:ok, %Session{}} = DataAccess.end_session(Scope.api(manager), session.id)
      assert DataAccess.end_session(Scope.api(manager), "not-an-id") == {:error, :not_found}
    end

    @tag evidence: "FM-21"
    test "does not record a refusal of either kind past the person's bound", c do
      person = reader(c)
      session = insert_session(c, person)
      stranger = reader(c)
      missing = "data.session.end_refused:principal:#{stranger.id}"
      in_decision = "data.session.end_refused_in_decision:principal:#{person.id}"
      RateLimits.stub_hits(%{missing => {:deny, 0}, in_decision => {:deny, 0}})

      assert DataAccess.end_session(Scope.api(stranger), session.id) == {:error, :forbidden}
      assert {:ok, %Session{}} = DataAccess.end_session(Scope.api(person), session.id)
      assert DataAccess.end_session(Scope.api(person), session.id) == {:error, :already_ended}

      assert_received {:hit, ^missing, 60_000, 60, 1}
      assert_received {:hit, ^in_decision, 60_000, 60, 1}
      assert [%Event{outcome: :allowed}] = events("data.session.end")
    end
  end

  describe "a deployment there" do
    test "a session ended while it waited for its role is answered as ended, not opened", c do
      person = reader(c)

      Hammox.stub(ClusterMock, :create_session, fn name, spec ->
        # A deployment ends the row while the role is being made, after the object was written.
        Process.send_after(
          c.watch,
          {:ehos_session, "MODIFIED",
           %{
             "metadata" => %{"name" => name},
             "spec" => spec,
             "status" => %{"conditions" => [condition("RoleApplied", "True")]}
           }},
          50
        )

        :ok
      end)

      Hammox.stub(ClusterMock, :end_session, fn _name, _at -> :ok end)

      task = Task.async(fn -> open(c, person, c.staging) end)
      Process.sleep(20)

      Repo.update_all(Session,
        set: [ended_at: DateTime.utc_now(), end_reason: :deployment, verifier: nil]
      )

      assert Task.await(task) == {:error, :already_ended}
    end

    @tag evidence: "D-149"
    test "a session the operator refuses during a rollout, before it applies, ends as the deployment's for its waiter",
         c do
      person = reader(c)

      Hammox.stub(ClusterMock, :create_session, fn name, spec ->
        refused = condition("Ended", "False", "DeploymentRollingOut", "A deployment rolls out.")

        Process.send_after(
          c.watch,
          {:ehos_session, "MODIFIED",
           %{
             "metadata" => %{"name" => name},
             "spec" => spec,
             "status" => %{"conditions" => [refused]}
           }},
          20
        )

        :ok
      end)

      assert open(c, person, c.staging) == {:error, {:session_refused, "A deployment rolls out."}}
      assert [%Session{end_reason: :deployment}] = Repo.all(Session)
    end

    @tag evidence: "D-149"
    test "ends every open session on its application × environment first, recorded, writing nothing to the cluster",
         c do
      open_one = insert_session(c, reader(c))
      other_environment = insert_session(c, reader(c), environment_id: c.production.id)
      already = insert_session(c, reader(c), ended_at: DateTime.utc_now(), end_reason: :ended)
      deployer = Scope.for_person(person_fixture())
      # Nothing is written to the cluster inside the deployment's transaction.
      Hammox.expect(ClusterMock, :end_session, 0, fn _name, _at -> :ok end)

      deployment_id = Ecto.UUID.generate()

      assert {:ok, :ok} =
               Repo.transact(fn ->
                 {:ok,
                  DataAccess.end_for_deployment(
                    deployer,
                    c.application.id,
                    c.staging.id,
                    deployment_id
                  )}
               end)

      assert %Session{end_reason: :deployment, verifier: nil} = Repo.get!(Session, open_one.id)
      assert %Session{ended_at: nil} = Repo.get!(Session, other_environment.id)
      assert %Session{end_reason: :ended} = Repo.get!(Session, already.id)

      assert [%Event{outcome: :allowed} = event] = events("data.session.end")
      assert event.details["deployment_id"] == deployment_id
      assert event.details["reason"] == "deployment"
    end

    test "a session the operator refuses while a deployment rolls out ends as the deployment's",
         c do
      session = insert_session(c, reader(c))

      DataAccess.observed(object(session, [condition("Ended", "True", "DeploymentRollingOut")]))

      assert %Session{end_reason: :deployment} = Repo.get!(Session, session.id)
    end
  end

  describe "what the cluster says" do
    test "an object whose role is dropped is deleted, and its session is gone once it is", c do
      session = insert_session(c, reader(c), ended_at: DateTime.utc_now(), end_reason: :ended)
      test = self()

      Hammox.expect(ClusterMock, :delete_session, fn name ->
        send(test, {:deleted, name})
        :ok
      end)

      assert DataAccess.observed(object(session, [condition("RoleDropped", "True")])) == :ok
      assert_received {:deleted, name}
      assert name == Session.object_name(session)

      assert DataAccess.gone(session.role) == :ok
      assert %Session{gone_at: %DateTime{}} = Repo.get!(Session, session.id)
    end

    test "a session the operator ended at its time is recorded as expired", c do
      session = insert_session(c, reader(c))

      DataAccess.observed(object(session, [condition("Ended", "True", "Expired")]))

      assert %Session{end_reason: :expired, verifier: nil} = Repo.get!(Session, session.id)
      assert [%Event{via: :governance} = event] = events("data.session.end")
      assert event.details["operator_reason"] == "Expired"
    end

    test "a pass ends a session whose object is gone, and deletes an object no session names",
         c do
      old = DateTime.add(DateTime.utc_now(), -120, :second)
      session = insert_session(c, reader(c), opened_at: old)
      test = self()

      Hammox.expect(ClusterMock, :delete_session, fn name ->
        send(test, {:deleted, name})
        :ok
      end)

      stray = %{
        "metadata" => %{
          "name" => "ehos-s-aaaaaaaaaaaaaaaaaaaa",
          "creationTimestamp" => DateTime.to_iso8601(old)
        },
        "spec" => %{"role" => "ehos_s_aaaaaaaaaaaaaaaaaaaa"}
      }

      assert DataAccess.reconcile([stray]) == :ok

      assert_received {:deleted, "ehos-s-aaaaaaaaaaaaaaaaaaaa"}
      assert %Session{end_reason: :gone, gone_at: %DateTime{}} = Repo.get!(Session, session.id)
    end
  end

  describe "a session id that names no session" do
    @tag evidence: "FM-21"
    test "is recorded as a refusal in the decision, cut short, for whoever may open somewhere",
         c do
      person = reader(c)
      unknown = Ecto.UUID.generate()
      long = String.duplicate("x", 100)

      assert DataAccess.get(Scope.api(person), unknown) == {:error, :not_found}
      assert DataAccess.end_session(Scope.api(person), long) == {:error, :not_found}

      assert [read] = events("data.session.read")
      assert [ended] = events("data.session.end")

      assert {read.outcome, read.reason, read.actor_id, read.details} ==
               {:refused, "not_found", person.id, %{"session" => unknown}}

      assert {ended.outcome, ended.reason, ended.details} ==
               {:refused, "not_found", %{"session" => String.duplicate("x", 64)}}
    end

    @tag evidence: "FM-21"
    test "is refused as a missing capability to someone who may open or manage nowhere" do
      member = person_fixture()
      bind_role(member, "ehos.member", :platform)

      assert DataAccess.get(Scope.api(member), Ecto.UUID.generate()) == {:error, :forbidden}
      assert DataAccess.end_session(Scope.api(member), 42) == {:error, :forbidden}

      assert [%Event{reason: "missing_capability", details: %{"session" => "42"}}] =
               events("data.session.end")

      assert [%Event{reason: "missing_capability"}] = events("data.session.read")
    end

    @tag evidence: "FM-21"
    test "is not recorded past the person's bound of refusals in the decision", c do
      person = reader(c)
      in_decision = "data.session.read_refused_in_decision:principal:#{person.id}"
      RateLimits.stub_hits(%{in_decision => {:deny, 0}})

      assert DataAccess.get(Scope.api(person), Ecto.UUID.generate()) == {:error, :not_found}

      assert_received {:hit, ^in_decision, 60_000, 60, 1}
      assert events("data.session.read") == []
    end
  end

  describe "someone who may open or manage sessions nowhere" do
    @tag evidence: "FM-21"
    test "sees the same refused row in their own activity, whatever the id or name names", c do
      member = person_fixture()
      bind_role(member, "ehos.member", :platform)
      scope = Scope.api(member)
      ids = [insert_session(c, reader(c)).id, Ecto.UUID.generate()] |> Enum.map(&String.upcase/1)
      names = [c.application.name, "nowhere"]
      write = Map.put(request(), "level", "write")

      for id <- ids do
        assert DataAccess.get(scope, id) == {:error, :forbidden}
        assert DataAccess.end_session(scope, id) == {:error, :forbidden}
      end

      for name <- names do
        assert DataAccess.list(scope, name, c.staging.name) == {:error, :forbidden}

        assert DataAccess.open(scope, name, c.staging.name, write, watch: c.watch) ==
                 {:error, :forbidden}
      end

      rows =
        for %{event: event} <- Principals.list_own_events(scope),
            do:
              {event.action, event.capability, event.reason, event.application_id,
               event.environment_id, event.subject_id, event.details}

      sessions =
        for id <- ids,
            action <- ["data.session.read", "data.session.end"],
            do: {action, %{"session" => id}}

      applications =
        for name <- names,
            {action, level} <- [
              {"data.session.read", %{}},
              {"data.session.open", %{"level" => "write"}}
            ],
            do:
              {action,
               Map.merge(%{"application" => name, "environment" => c.staging.name}, level)}

      assert Enum.sort(rows) ==
               Enum.sort(
                 for {action, details} <- sessions ++ applications,
                     do: {action, "ehos.data.read", "missing_capability", nil, nil, nil, details}
               )
    end

    @tag evidence: "FM-21"
    test "still reads and ends their own session, once they hold nothing", c do
      person = person_fixture()
      binding = bind_role(person, "ehos.data_reader", {:application, c.application.id})
      session = insert_session(c, person)
      Repo.delete!(binding)

      assert {:ok, read} = DataAccess.get(Scope.api(person), session.id)
      assert {read.id, read.person_id} == {session.id, person.id}
      assert events("data.session.read") == []

      assert {:ok, ended} = DataAccess.end_session(Scope.api(person), session.id)
      assert {ended.id, ended.end_reason} == {session.id, :ended}

      assert [%Event{outcome: :allowed, actor_id: actor_id}] = events("data.session.end")
      assert actor_id == person.id
    end
  end

  describe "a refused read or end of a session" do
    @tag evidence: "FM-21"
    test "names the session, and not its person, whom the caller may not know", c do
      person = reader(c)
      session = insert_session(c, person)
      stranger = reader(c)

      assert DataAccess.get(Scope.api(stranger), session.id) == {:error, :forbidden}
      assert DataAccess.end_session(Scope.api(stranger), session.id) == {:error, :forbidden}

      for action <- ["data.session.read", "data.session.end"] do
        assert [event] = events(action)

        assert {event.actor_id, event.subject_id, event.details} ==
                 {stranger.id, nil, %{"session" => session.id}}
      end
    end
  end

  describe "listing the sessions" do
    test "refuses someone who may open or manage none anywhere, as for a name that is not", c do
      member = person_fixture()
      bind_role(member, "ehos.member", :platform)

      assert DataAccess.list(Scope.api(member), c.application.name, c.staging.name) ==
               {:error, :forbidden}

      assert DataAccess.list(Scope.api(reader(c)), c.application.name, c.staging.name) ==
               {:ok, []}
    end

    test "answers what it lists and whose, and records nothing for someone it refuses", c do
      member = person_fixture()
      bind_role(member, "ehos.member", :platform)
      manager = person_fixture()
      bind_role(manager, "ehos.application_administrator", {:application, c.application.id})
      reader = reader(c)
      own = insert_session(c, reader, opened_at: DateTime.add(DateTime.utc_now(), -60, :second))
      others = insert_session(c, reader(c))

      assert DataAccess.open_sessions(Scope.api(member), c.application, c.staging) == :none

      assert ids(DataAccess.open_sessions(Scope.api(reader), c.application, c.staging)) ==
               {:own, [own.id]}

      assert ids(DataAccess.open_sessions(Scope.api(manager), c.application, c.staging)) ==
               {:every, [others.id, own.id]}

      assert events("data.session.read") == []
    end
  end

  describe "reading a session" do
    test "shows it to its person and to whoever manages role bindings there, and to no one else",
         c do
      person = reader(c)
      session = insert_session(c, person)
      manager = person_fixture()
      bind_role(manager, "ehos.application_administrator", {:application, c.application.id})

      assert {:ok, %Session{id: id}} = DataAccess.get(Scope.api(person), session.id)
      assert id == session.id
      assert {:ok, %Session{}} = DataAccess.get(Scope.api(manager), session.id)
      assert DataAccess.get(Scope.api(reader(c)), session.id) == {:error, :forbidden}
      assert DataAccess.get(Scope.api(person), Ecto.UUID.generate()) == {:error, :not_found}
      assert DataAccess.get(Scope.api(person), 42) == {:error, :not_found}

      assert [%Session{id: ^id}] = DataAccess.mine(Scope.api(person))
      assert DataAccess.mine(nil) == []

      assert {:ok, [%Session{id: ^id}]} =
               DataAccess.list(Scope.api(manager), c.application.name, c.staging.name)
    end

    # #1656: a client sets its search_path to the schema whose groups the role joins.
    test "names the schema of the application's binding on the session's instance", c do
      session = insert_session(c, reader(c))
      other = Repo.insert!(%Application{name: "other#{System.unique_integer([:positive])}"})
      used_binding(other, c.staging, c.resource)
      binding = binding(c.application, c.staging)

      assert DataAccess.connection(session).database == %{
               host: DataAccess.instance_host(c.resource),
               port: 5432,
               name: "apps",
               user: session.role,
               schema: binding.schema
             }

      # A binding gone, or one on another instance, is not the schema the role's groups are of.
      Repo.update!(Ecto.Changeset.change(binding, resource_id: resource_fixture(serves: nil).id))
      assert DataAccess.connection(session).database.schema == nil
      Repo.delete!(binding)
      assert DataAccess.connection(session).database.schema == nil
    end

    @tag evidence: "FM-21"
    test "does not record a refused read or list past the person's bound, and records another's",
         c do
      session = insert_session(c, reader(c))
      looping = reader(c)
      member = person_fixture()
      bind_role(member, "ehos.member", :platform)
      missing = "data.session.read_refused:principal:#{looping.id}"
      listing = "data.session.read_refused:principal:#{member.id}"
      RateLimits.stub_hits(%{missing => {:deny, 0}, listing => {:deny, 0}})

      assert DataAccess.get(Scope.api(looping), session.id) == {:error, :forbidden}

      assert DataAccess.list(Scope.api(member), c.application.name, c.staging.name) ==
               {:error, :forbidden}

      assert_received {:hit, ^missing, 60_000, 60, 1}
      assert_received {:hit, ^listing, 60_000, 60, 1}
      assert events("data.session.read") == []

      other = reader(c)
      assert DataAccess.get(Scope.api(other), session.id) == {:error, :forbidden}

      assert [%Event{outcome: :refused, reason: "missing_capability", actor_id: actor}] =
               events("data.session.read")

      assert actor == other.id
    end

    test "reads the chart's ceiling, eight hours unless it sets less, and refuses another" do
      assert DataAccess.from_env!(%{}) ==
               [
                 max_session_ttl: 28_800,
                 production_binding: %{default_duration: 86_400, max_duration: 604_800},
                 data_namespace: "ehos-data",
                 data_ca_file: nil,
                 gateway_ca_file: nil
               ]

      assert DataAccess.from_env!(%{
               "EHOS_DATA_ACCESS" =>
                 ~s({"maxSessionTtl":7200,"productionBinding":{"defaultDuration":14400,"maxDuration":7776000}}),
               "EHOS_DATA_NAMESPACE" => "data",
               "EHOS_DATA_CA_FILE" => "/etc/ehos/data-ca/ca.crt",
               "EHOS_GATEWAY_CA_FILE" => "/etc/ehos/gateway-ca/ca.crt"
             }) ==
               [
                 max_session_ttl: 7_200,
                 production_binding: %{default_duration: 14_400, max_duration: 7_776_000},
                 data_namespace: "data",
                 data_ca_file: "/etc/ehos/data-ca/ca.crt",
                 gateway_ca_file: "/etc/ehos/gateway-ca/ca.crt"
               ]

      assert_raise ArgumentError, fn ->
        DataAccess.from_env!(%{"EHOS_DATA_ACCESS" => ~s({"maxSessionTtl":60})})
      end
    end

    # D-203: a maximum past 90 days, a default past the maximum, or a time that is not whole hours
    # stops the governance plane at boot, as the chart refuses them earlier.
    test "reads how long a role binding to production data lasts, and refuses another" do
      for binding <- [
            ~s({"defaultDuration":86400,"maxDuration":7779600}),
            ~s({"defaultDuration":90000,"maxDuration":86400}),
            ~s({"defaultDuration":5400,"maxDuration":86400}),
            ~s({"defaultDuration":0,"maxDuration":86400}),
            ~s({"maxDuration":86400}),
            ~s("24h")
          ] do
        assert_raise ArgumentError, fn ->
          DataAccess.from_env!(%{"EHOS_DATA_ACCESS" => ~s({"productionBinding":#{binding}})})
        end
      end
    end

    # A misspelled key would otherwise leave its setting at the default without a word.
    test "refuses a key it does not know" do
      for access <- [~s({"maxSesionTtl":3600}), ~s({"productionBindings":{}}), ~s([])] do
        assert_raise ArgumentError, fn ->
          DataAccess.from_env!(%{"EHOS_DATA_ACCESS" => access})
        end
      end
    end
  end

  # #1686: a session whose person lost the right is ended at the watch's next pass, with no
  # tunnel open, so its role cannot sign in from elsewhere until it expires.
  describe "a session whose person no longer may hold it" do
    test "is ended as revoked once its role binding is removed, recorded", c do
      person = person_fixture()

      binding =
        bind_role(person, "ehos.data_reader", {:application, c.application.id, c.staging.id})

      session = insert_session(c, person)
      kept = insert_session(c, reader(c))
      test = self()

      Hammox.expect(ClusterMock, :end_session, fn name, _at ->
        send(test, {:ended, name})
        :ok
      end)

      assert :ok = DataAccess.revoke_unheld()
      assert %Session{ended_at: nil} = Repo.get!(Session, session.id)

      Repo.delete!(binding)
      assert :ok = DataAccess.revoke_unheld()

      assert %Session{end_reason: :revoked, verifier: nil} = Repo.get!(Session, session.id)
      assert_received {:ended, name}
      assert name == Session.object_name(session)
      assert [%Event{details: %{"reason" => "revoked"}}] = events("data.session.end")
      assert %Session{ended_at: nil} = Repo.get!(Session, kept.id)
    end

    @tag evidence: "D-203"
    test "in production, is ended as revoked once its role binding's end has passed", c do
      person = person_fixture()

      binding =
        bind_role(person, "ehos.data_reader", {:application, c.application.id, c.production.id})

      session = insert_session(c, person, environment_id: c.production.id)

      assert :ok = DataAccess.revoke_unheld()
      assert %Session{ended_at: nil} = Repo.get!(Session, session.id)

      binding |> Ecto.Changeset.change(expires_at: DateTime.utc_now(:second)) |> Repo.update!()
      assert :ok = DataAccess.revoke_unheld()

      assert %Session{end_reason: :revoked} = Repo.get!(Session, session.id)
    end

    test "is ended once its person is disabled", c do
      person = reader(c)
      session = insert_session(c, person)
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator", :platform)

      assert {:ok, _disabled} = Ehos.Accounts.disable_person(Scope.api(administrator), person)
      assert :ok = DataAccess.revoke_unheld()

      assert %Session{end_reason: :revoked} = Repo.get!(Session, session.id)
    end

    test "is ended by the watch's pass, also while the cluster does not list the sessions", c do
      session = insert_session(c, person_fixture())
      test = self()
      Hammox.stub(ClusterMock, :list_sessions, fn -> {:error, :timeout} end)

      Hammox.stub(ClusterMock, :end_session, fn name, _at ->
        send(test, {:ended, name})
        :ok
      end)

      start_supervised!({Watch, name: :"watch_#{System.unique_integer([:positive])}"}, id: :pass)

      assert_receive {:ended, name}, 2_000
      assert name == Session.object_name(session)
      assert %Session{end_reason: :revoked} = Repo.get!(Session, session.id)
    end

    test "is ended as revoked once the chart no longer lists its instance, recorded", c do
      person = reader(c)
      session = insert_session(c, person)
      test = self()

      Hammox.expect(ClusterMock, :end_session, fn name, _at ->
        send(test, {:ended, name})
        :ok
      end)

      assert :ok = DataAccess.revoke_unheld()
      assert %Session{ended_at: nil} = Repo.get!(Session, session.id)

      Repo.update!(Ecto.Changeset.change(c.resource, listed: false))
      assert :ok = DataAccess.revoke_unheld()

      assert %Session{end_reason: :revoked, verifier: nil} = Repo.get!(Session, session.id)
      assert_received {:ended, name}
      assert name == Session.object_name(session)

      assert [%Event{details: details}] = events("data.session.end")

      assert Map.take(details, ["reason", "resource", "listed"]) ==
               %{"reason" => "revoked", "resource" => c.resource.name, "listed" => false}
    end

    test "is left alone once it expired or ended", c do
      person = person_fixture()
      expired = insert_session(c, person, expires_at: DateTime.add(DateTime.utc_now(), -1))
      ended = insert_session(c, person, ended_at: DateTime.utc_now(), end_reason: :ended)

      assert :ok = DataAccess.revoke_unheld()

      assert %Session{ended_at: nil} = Repo.get!(Session, expired.id)
      assert %Session{end_reason: :ended} = Repo.get!(Session, ended.id)
      assert events("data.session.end") == []
    end
  end

  describe "the operator's end of an open session" do
    test "is recorded as its role gone when the same report says it was applied", c do
      session = insert_session(c, reader(c), applied_at: nil)

      DataAccess.observed(
        object(session, [
          condition("RoleApplied", "True"),
          condition("Ended", "True", "SecretReplaced")
        ])
      )

      assert %Session{end_reason: :gone} = Repo.get!(Session, session.id)
    end

    test "is recorded as its role gone, not as a refusal", c do
      session = insert_session(c, reader(c))

      DataAccess.observed(object(session, [condition("Ended", "True", "SecretReplaced")]))

      assert %Session{end_reason: :gone} = Repo.get!(Session, session.id)
    end
  end

  describe "a session in production and the end of its role binding" do
    # D-203: a session never outlives the role binding it is held through.
    @describetag evidence: "D-203"

    setup c do
      mock_create_session(c.watch, :applied, self())
      person = person_fixture()

      binding =
        bind_role(person, "ehos.data_reader", {:application, c.application.id, c.production.id})

      %{person: person, binding: binding}
    end

    test "ends at its role binding's end, less the clock margin, whatever it asked, and says so",
         c do
      binding_end = ends_in(c.binding, 1_800)

      assert {:ok, %Session{} = session} =
               open(c, c.person, c.production, %{"ttl" => 3_600})

      assert session.expires_at == bound(binding_end)
      assert session.ends_with_role_binding

      assert [%Event{outcome: :allowed, details: details}] = events("data.session.open")
      assert details["role_binding"] == c.binding.id
      assert details["role_binding_expires_at"] == DateTime.to_iso8601(binding_end)
      assert details["role_binding_reason"] == c.binding.reason
    end

    test "keeps the time it asked when its role binding ends later", c do
      _binding_end = ends_in(c.binding, 7_200)

      assert {:ok, %Session{} = session} = open(c, c.person, c.production, %{"ttl" => 600})

      assert DateTime.diff(session.expires_at, session.opened_at) == 600
      refute session.ends_with_role_binding
    end

    test "is refused when its role binding ends in less than a minute, and recorded", c do
      binding_end = ends_in(c.binding, 69)

      assert open(c, c.person, c.production) == {:error, {:binding_ends, binding_end}}

      assert [%Event{outcome: :refused, reason: "binding_ends", details: details}] =
               events("data.session.open")

      assert details["role_binding_expires_at"] == DateTime.to_iso8601(binding_end)
      assert Repo.all(Session) == []
    end

    test "has its end, and its object's, moved earlier when its role binding is shortened", c do
      session = insert_session(c, c.person, environment_id: c.production.id)
      kept = insert_session(c, reader(c))
      binding_end = ends_in(c.binding, 600)
      bound = bound(binding_end)
      test = self()

      Hammox.expect(ClusterMock, :end_session, fn name, at ->
        send(test, {:moved, name, at})
        :ok
      end)

      assert :ok = DataAccess.revoke_unheld()

      assert %Session{ended_at: nil, expires_at: ^bound, ends_with_role_binding: true} =
               Repo.get!(Session, session.id)

      assert_received {:moved, name, ^bound}
      assert name == Session.object_name(session)
      assert Repo.get!(Session, kept.id).expires_at == kept.expires_at

      # A second pass finds nothing later than the role binding, and moves nothing.
      assert :ok = DataAccess.revoke_unheld()
      refute_received {:moved, _name, _at}
    end

    test "has its object's end moved again by the watch when the move failed", c do
      session = insert_session(c, c.person, environment_id: c.production.id)
      binding_end = ends_in(c.binding, 600)
      bound = bound(binding_end)
      test = self()

      Hammox.expect(ClusterMock, :end_session, fn _name, _at -> {:error, :timeout} end)
      assert :ok = DataAccess.revoke_unheld()

      Hammox.expect(ClusterMock, :end_session, fn name, at ->
        send(test, {:moved, name, at})
        :ok
      end)

      assert :ok =
               DataAccess.observed(%{
                 "metadata" => %{"name" => Session.object_name(session)},
                 "spec" => %{
                   "role" => session.role,
                   "end" => DateTime.to_iso8601(session.expires_at)
                 },
                 "status" => %{"conditions" => [condition("RoleApplied", "True")]}
               })

      assert_received {:moved, _name, ^bound}
    end

    test "ends as revoked once its role binding is removed", c do
      session = insert_session(c, c.person, environment_id: c.production.id)
      Repo.delete!(c.binding)

      assert :ok = DataAccess.revoke_unheld()

      assert %Session{end_reason: :revoked} = Repo.get!(Session, session.id)
    end
  end

  describe "binding the data roles" do
    @tag evidence: "P-6"
    test "an application's administrator binds the reader in production, never the writer", c do
      administrator = person_fixture()
      bind_role(administrator, "ehos.application_administrator", {:application, c.application.id})
      person = person_fixture()
      at = {:application, c.application.id, c.production.id}

      assert {:ok, _binding} =
               RoleBindings.bind(
                 Scope.for_person(administrator),
                 person.id,
                 "ehos.data_reader",
                 at,
                 %{reason: "Check the invoices of ticket 4711"}
               )

      assert RoleBindings.bind(
               Scope.for_person(administrator),
               person.id,
               "ehos.data_writer",
               at,
               %{reason: "Check the invoices of ticket 4711"}
             ) == {:error, :escalation}
    end

    test "a reader bound in an environment is not said to add nothing beside a wider binding",
         c do
      at = {:application, c.application.id, c.production.id}

      assert RoleBindings.included_by([{:platform, "ehos.administrator"}], at, "ehos.data_reader") ==
               nil

      # D-203: nor beside a wider role, or the writer, bound there by name.
      for role <- ["ehos.administrator", "ehos.application_administrator", "ehos.data_writer"] do
        assert RoleBindings.included_by([{at, role}], at, "ehos.data_reader") == nil, role
      end

      assert RoleBindings.included_by([{:platform, "ehos.administrator"}], at, "ehos.log_reader") ==
               {:platform, "ehos.administrator"}
    end

    test "the writer is bound only at one application × environment", c do
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator", :platform)

      assert RoleBindings.bind(
               Scope.for_person(administrator),
               person_fixture().id,
               "ehos.data_writer",
               {:application, c.application.id}
             ) == {:error, :environment_only}
    end
  end

  defp open(c, person, environment, overrides \\ %{}),
    do:
      DataAccess.open(
        Scope.api(person),
        c.application.name,
        environment.name,
        Map.merge(request(), overrides),
        watch: c.watch
      )

  # A role binding's end less the clock margin, as a session's end is kept.
  defp bound(binding_end), do: DateTime.add(binding_end, -10_000_000, :microsecond)

  # The role binding's end moved to `seconds` from now, to the second, as the database keeps it.
  defp ends_in(binding, seconds) do
    binding_end = DateTime.add(DateTime.utc_now(:second), seconds, :second)
    binding |> Ecto.Changeset.change(expires_at: binding_end) |> Repo.update!()
    binding_end
  end

  defp request, do: %{"level" => "read", "verifier" => verifier(), "publicKey" => @public_key}

  defp verifier do
    salt = Base.encode64(String.duplicate("s", 16))
    key = Base.encode64(String.duplicate("k", 32))
    "SCRAM-SHA-256$4096:#{salt}$#{key}:#{key}"
  end

  defp reader(c) do
    person = person_fixture()
    bind_role(person, "ehos.data_reader", {:application, c.application.id, c.staging.id})
    person
  end

  defp used_binding(application, environment, resource) do
    Repo.insert!(%Binding{
      environment_id: environment.id,
      kind: "postgres",
      resource_id: resource.id,
      application_id: application.id,
      schema: "ehos_#{System.unique_integer([:positive])}",
      used_at: DateTime.utc_now(:second)
    })
  end

  defp binding(application, environment),
    do:
      Repo.get_by!(Binding,
        application_id: application.id,
        environment_id: environment.id,
        kind: "postgres"
      )

  defp share_of(resource, connections),
    do: Repo.update!(Ecto.Changeset.change(resource, session_connections: connections))

  defp insert_session(c, person, fields \\ []) do
    now = DateTime.utc_now()
    ended? = Keyword.has_key?(fields, :ended_at)

    struct!(
      %Session{
        person_id: person.id,
        application_id: c.application.id,
        environment_id: c.staging.id,
        resource_id: c.resource.id,
        level: :read,
        role: "ehos_s_" <> String.pad_leading("#{System.unique_integer([:positive])}", 20, "0"),
        verifier: if(ended?, do: nil, else: verifier()),
        public_key: @public_key,
        opened_at: now,
        applied_at: now,
        expires_at: DateTime.add(now, 3_600, :second)
      },
      fields
    )
    |> Repo.insert!()
  end

  defp object(session, conditions) do
    %{
      "metadata" => %{"name" => Session.object_name(session)},
      "spec" => %{
        "role" => session.role,
        "end" => DateTime.to_iso8601(DateTime.truncate(session.expires_at, :second))
      },
      "status" => %{"conditions" => conditions}
    }
  end

  defp condition(type, status, reason \\ "Done", message \\ "Done."),
    do: %{"type" => type, "status" => status, "reason" => reason, "message" => message}

  defp ids({whose, sessions}), do: {whose, Enum.map(sessions, & &1.id)}

  defp events(action),
    do: Repo.all(from e in Event, where: e.action == ^action, order_by: e.occurred_at)

  # The object a session writes, answered by the operator as `answer` says: its role applied, the
  # session ended before that, or nothing at all.
  defp mock_create_session(watch, answer, test) do
    Hammox.stub(ClusterMock, :create_session, fn name, spec ->
      send(test, {:created, name, spec})

      conditions =
        case answer do
          :applied -> [condition("RoleApplied", "True")]
          :refused -> [condition("Ended", "False", "NoDeployment", "There is no deployment.")]
          :silent -> nil
        end

      _sent =
        conditions &&
          Process.send_after(
            watch,
            {:ehos_session, "MODIFIED",
             %{
               "metadata" => %{"name" => name},
               "spec" => spec,
               "status" => %{"conditions" => conditions}
             }},
            20
          )

      :ok
    end)
  end
end
