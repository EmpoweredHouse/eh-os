defmodule EhosWeb.DataSessionsLiveTest do
  # D-116 in the console: an environment's tab lists the data sessions open there, and a person's
  # own page lists theirs, each ended as the API ends it.
  use EhosWeb.ConnCase, async: true

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Hammox
  import Ehos.ClusterMocks

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.DataAccess.{ClusterMock, Session}
  alias Ehos.Deployments
  alias Ehos.Repo

  # An environment's page reads its state from the cluster when it opens.
  setup do: mock_environment_status_not_found()

  @moduletag evidence: "D-116"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    environment = environment_fixture()
    resource = resource_fixture(serves: :non_production)
    default_binding_fixture(environment, resource)

    mock_apply_application_ok()
    mock_apply_deployment_ok()

    name = "books#{System.unique_integer([:positive])}"

    {:ok, _deployment} =
      Deployments.deploy(Scope.for_person(administrator), environment, @image, manifest(name))

    application = Applications.get_application_by_name(name)

    manager = person_fixture()

    bind_role(
      manager,
      "ehos.application_administrator",
      {:application, application.id, environment.id}
    )

    %{application: application, environment: environment, resource: resource, manager: manager}
  end

  describe "an environment's tab" do
    test "lists every open session there for whoever manages role bindings, who ends one", c do
      reader = reader(c)
      session = insert_session(c, reader)
      ended = insert_session(c, reader, ended_at: DateTime.utc_now(), end_reason: :ended)
      view = tab(c, c.manager)

      assert has_element?(view, "#data-sessions")
      assert has_element?(view, "#data-session-#{session.id}", reader.email)
      assert has_element?(view, "#data-session-level-#{session.id}", "Read")
      refute has_element?(view, "#data-session-#{ended.id}")

      mock_end_session(view)

      view |> element("#end-data-session-#{session.id}") |> render_click()

      assert_received {:ended, name}
      assert name == Session.object_name(session)

      assert has_element?(
               view,
               "#flash-info",
               "You ended the data session #{session.role} of #{reader.email}."
             )

      refute has_element?(view, "#data-session-#{session.id}")
      assert has_element?(view, "#no-data-sessions")

      assert %Session{end_reason: :ended, ended_by_id: by} = Repo.get!(Session, session.id)
      assert by == c.manager.id
      assert [%Event{outcome: :allowed}] = events("data.session.end", c.manager)
    end

    test "lists only their own sessions for a person who may open one and deploys there", c do
      deployer = reader(c)

      bind_role(
        deployer,
        "ehos.registrar",
        {:application, c.application.id, c.environment.id}
      )

      own = insert_session(c, deployer)
      others = insert_session(c, reader(c))
      view = tab(c, deployer)

      assert has_element?(view, "#data-session-#{own.id}")
      refute has_element?(view, "#data-session-#{others.id}")
    end

    test "lists only their own sessions for someone who manages role bindings elsewhere", c do
      elsewhere = environment_fixture()
      manager = person_fixture()

      bind_role(
        manager,
        "ehos.application_administrator",
        {:application, c.application.id, elsewhere.id}
      )

      bind_role(manager, "ehos.registrar", {:application, c.application.id})
      others = insert_session(c, reader(c))
      view = tab(c, manager)

      assert has_element?(view, "#data-sessions")
      refute has_element?(view, "#data-session-#{others.id}")
      assert has_element?(view, "#no-data-sessions", "You have no open data session here.")
    end

    test "shows no section, and records no refusal, for someone who may only deploy there", c do
      deployer = person_fixture()

      bind_role(
        deployer,
        "ehos.registrar",
        {:application, c.application.id, c.environment.id}
      )

      insert_session(c, reader(c))
      view = tab(c, deployer)

      assert has_element?(view, "#object-switcher-#{c.environment.name}[aria-current='page']")
      refute has_element?(view, "#data-sessions")
      assert events("data.session.read", deployer) == []
    end

    test "says the refusal of a session ended meanwhile in the flash", c do
      session = insert_session(c, reader(c))
      view = tab(c, c.manager)

      Repo.update_all(from(s in Session, where: s.id == ^session.id),
        set: [ended_at: DateTime.utc_now(), end_reason: :expired]
      )

      view |> element("#end-data-session-#{session.id}") |> render_click()

      assert has_element?(view, "#flash-error", "The data session already ended.")
      refute has_element?(view, "#data-session-#{session.id}")
    end
  end

  describe "a person's own page" do
    test "lists their open sessions in every application, and ends one", c do
      reader = reader(c)
      own = insert_session(c, reader)
      others = insert_session(c, reader(c))

      {:ok, view, _html} = c.conn |> log_in_person(reader) |> live(~p"/account/data-sessions")

      assert has_element?(view, "#data-session-#{own.id}", c.application.name)
      assert has_element?(view, "#data-session-#{own.id}", c.environment.name)
      refute has_element?(view, "#data-session-#{others.id}")

      mock_end_session(view)

      view |> element("#end-data-session-#{own.id}") |> render_click()

      assert has_element?(view, "#flash-info", "You ended your data session #{own.role}.")
      assert has_element?(view, "#no-my-data-sessions")
      assert %Session{end_reason: :ended} = Repo.get!(Session, own.id)
    end

    @tag evidence: "D-203"
    test "says of a session that its role binding ends it, and who can extend that", c do
      reader = reader(c)
      bound = insert_session(c, reader, ends_with_role_binding: true)
      # One open session per person there: another person's asked its own end.
      asked = insert_session(c, reader(c))

      {:ok, view, _html} = c.conn |> log_in_person(reader) |> live(~p"/account/data-sessions")

      assert has_element?(
               view,
               "#data-session-binding-ends-#{bound.id}",
               "It ends with its role binding. If a person who manages role bindings there " <>
                 "extends the role binding, a new data session can last longer."
             )

      tab = tab(c, c.manager)
      assert has_element?(tab, "#data-session-binding-ends-#{bound.id}")
      assert has_element?(tab, "#data-session-#{asked.id}")
      refute has_element?(tab, "#data-session-binding-ends-#{asked.id}")
    end

    test "refuses to end a session that is not theirs, and records the refusal", c do
      stranger = person_fixture()
      session = insert_session(c, reader(c))

      {:ok, view, _html} = c.conn |> log_in_person(stranger) |> live(~p"/account/data-sessions")

      assert has_element?(view, "#no-my-data-sessions")

      render_click(view, "end_data_session", %{"id" => session.id})

      assert has_element?(view, "#flash-error", "You cannot see or end this data session.")
      assert %Session{ended_at: nil} = Repo.get!(Session, session.id)
      assert [%Event{outcome: :refused}] = events("data.session.end", stranger)
    end
  end

  defp tab(c, person) do
    {:ok, view, _html} =
      c.conn
      |> log_in_person(person)
      |> live(~p"/applications/#{c.application.name}/environments/#{c.environment.name}")

    view
  end

  defp reader(c) do
    person = person_fixture()
    bind_role(person, "ehos.data_reader", {:application, c.application.id, c.environment.id})
    person
  end

  defp insert_session(c, person, fields \\ []) do
    now = DateTime.utc_now()

    struct!(
      %Session{
        person_id: person.id,
        application_id: c.application.id,
        environment_id: c.environment.id,
        resource_id: c.resource.id,
        level: :read,
        role: "ehos_s_" <> String.pad_leading("#{System.unique_integer([:positive])}", 20, "0"),
        public_key: Ehos.DataAccessFixtures.session_key().public_key,
        opened_at: now,
        applied_at: now,
        expires_at: DateTime.add(now, 3_600, :second)
      },
      fields
    )
    |> Repo.insert!()
  end

  defp events(action, actor),
    do: Repo.all(from e in Event, where: e.action == ^action and e.actor_id == ^actor.id)

  defp manifest(name) do
    @v2
    |> File.read!()
    |> Jason.decode!()
    |> rename_manifest_v2(name)
    |> Map.put("ehos_yaml", "ehos.yaml/v2")
    |> Jason.encode!()
  end

  # The session's object is ended once, from the view's process; its name is sent to the test.
  defp mock_end_session(view) do
    test = self()
    allow(ClusterMock, test, view.pid)

    expect(ClusterMock, :end_session, fn name, _at ->
      send(test, {:ended, name})
      :ok
    end)
  end
end
