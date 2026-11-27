defmodule EhosWeb.DataSessionControllerTest do
  # D-116, D-171: a person's data sessions through EHOS's API, by the functions the console will
  # call. Not async: the watch of the sessions runs under its own name, calling the cluster's mock.
  use EhosWeb.ConnCase, async: false

  @public_key Ehos.DataAccessFixtures.session_key().public_key
  @ca File.read!("test/support/fixtures/certificates/ca-ehos-localhost.pem")

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures, only: [bind_role: 3, environment_fixture: 1]
  import Ehos.ResourcesFixtures, only: [resource_fixture: 1]

  alias Ehos.Applications.Application
  alias Ehos.DataAccess.{ClusterMock, Session, Watch}
  alias Ehos.Repo
  alias Ehos.Resources.Binding

  @moduletag :capture_log

  setup do
    Hammox.set_mox_global()
    Hammox.stub(ClusterMock, :list_sessions, fn -> {:ok, []} end)

    Hammox.stub(ClusterMock, :watch_sessions, fn _receiver ->
      {:ok, spawn_link(fn -> Process.sleep(:infinity) end)}
    end)

    Hammox.stub(ClusterMock, :end_session, fn _name, _at -> :ok end)
    Hammox.stub(Ehos.DataAccess.SettingsMock, :data_ca, fn -> {:ok, @ca} end)
    Hammox.stub(Ehos.DataAccess.SettingsMock, :gateway_ca, fn -> {:ok, @ca} end)

    # The operator's answer: the role is applied as soon as the object is written.
    Hammox.stub(ClusterMock, :create_session, fn name, spec ->
      object = %{
        "metadata" => %{"name" => name},
        "spec" => spec,
        "status" => %{
          "conditions" => [%{"type" => "RoleApplied", "status" => "True", "reason" => "Applied"}]
        }
      }

      Process.send_after(Watch, {:ehos_session, "MODIFIED", object}, 10)
      :ok
    end)

    start_supervised!({Watch, wait: 500, interval: 60_000})

    application = Repo.insert!(%Application{name: "ledger#{System.unique_integer([:positive])}"})
    staging = environment_fixture(%{type: "ephemeral"})
    resource = resource_fixture(serves: nil)

    binding =
      Repo.insert!(%Binding{
        environment_id: staging.id,
        kind: "postgres",
        resource_id: resource.id,
        application_id: application.id,
        schema: "ehos_#{System.unique_integer([:positive])}",
        used_at: DateTime.utc_now(:second)
      })

    person = person_fixture()
    bind_role(person, "ehos.data_reader", {:application, application.id})

    %{application: application, staging: staging, person: person, schema: binding.schema}
  end

  test "opens a session, shows it, lists it, and ends it", %{conn: conn} = c do
    created =
      conn
      |> as(c.person)
      |> post(base(c), Jason.encode!(body()))
      |> json_response(201)

    assert %{"session" => %{"id" => id, "state" => "open", "level" => "read"} = session} = created
    assert session["application"] == c.application.name
    assert session["role"] =~ ~r/\Aehos_s_[a-z0-9]{20}\z/
    refute Jason.encode!(created) =~ "SCRAM"

    # D-179, D-181: how to reach it, none of it a secret.
    assert session["tunnel"] == %{
             "url" => "wss://data.ehos.test/v1/sessions/#{id}/tunnel",
             "protocol" => "ehos-tunnel.v1"
           }

    assert %{"port" => 5432, "name" => "apps", "user" => user, "host" => host} =
             session["database"]

    assert user == session["role"]
    # #1656: the schema of the application's binding, for the client's search_path.
    assert session["database"]["schema"] == c.schema
    assert host =~ ~r/-rw\.ehos-data\.svc\z/
    assert %{"certificate" => _, "keySha256" => _} = session["dataCa"]
    assert %{"certificate" => _, "keySha256" => _} = session["gatewayCa"]

    assert %{"session" => %{"id" => ^id, "state" => "open", "database" => database}} =
             conn |> as(c.person) |> get("/api/v1/sessions/#{id}") |> json_response(200)

    assert database == session["database"]

    assert %{"sessions" => [%{"id" => ^id}]} =
             conn |> as(c.person) |> get(base(c)) |> json_response(200)

    assert %{"sessions" => [%{"id" => ^id}]} =
             conn |> as(c.person) |> get("/api/v1/sessions") |> json_response(200)

    assert conn |> as(c.person) |> delete("/api/v1/sessions/#{id}") |> json_response(200) ==
             %{"session" => %{"id" => id, "state" => "ended"}}

    assert %Session{end_reason: :ended, verifier: nil} = Repo.get!(Session, id)

    assert %{"error" => "already_ended"} =
             conn |> as(c.person) |> delete("/api/v1/sessions/#{id}") |> json_response(409)
  end

  test "answers the data CA and the gateway CA a client keeps", %{conn: conn} = c do
    assert %{"dataCa" => %{"certificate" => data}, "gatewayCa" => %{"certificate" => gateway}} =
             conn |> as(c.person) |> get("/api/v1/data-ca") |> json_response(200)

    assert data == @ca
    assert gateway == @ca
  end

  test "answers a session with no CA where the installation gives none", %{conn: conn} = c do
    Hammox.stub(Ehos.DataAccess.SettingsMock, :data_ca, fn -> {:error, :missing} end)

    assert %{"session" => %{"dataCa" => nil, "gatewayCa" => %{}}} =
             conn |> as(c.person) |> post(base(c), Jason.encode!(body())) |> json_response(201)
  end

  test "answers no session it does not know", %{conn: conn} = c do
    assert %{"error" => "not_found"} =
             conn
             |> as(c.person)
             |> get("/api/v1/sessions/#{Ecto.UUID.generate()}")
             |> json_response(404)
  end

  test "answers no CA where the installation gives none", %{conn: conn} = c do
    Hammox.stub(Ehos.DataAccess.SettingsMock, :gateway_ca, fn -> {:error, :missing} end)

    assert %{"error" => "not_found"} =
             conn |> as(c.person) |> get("/api/v1/data-ca") |> json_response(404)
  end

  test "refuses a person without the capability, with what to ask for", %{conn: conn} = c do
    stranger = person_fixture()

    assert %{"error" => "forbidden", "message" => message} =
             conn
             |> as(stranger)
             |> post(base(c), Jason.encode!(body()))
             |> json_response(403)

    assert message =~ "ehos.data_reader"
  end

  test "refuses a reader a write session, naming the role that grants writing",
       %{conn: conn} = c do
    assert %{"error" => "forbidden", "message" => message} =
             conn
             |> as(c.person)
             |> post(base(c), Jason.encode!(%{body() | "level" => "write"}))
             |> json_response(403)

    assert message =~ "ehos.data_writer"
  end

  test "refuses a value that is not a verifier, naming the field", %{conn: conn} = c do
    assert %{"error" => "invalid", "fields" => %{"verifier" => [_rule]}} =
             conn
             |> as(c.person)
             |> post(base(c), Jason.encode!(%{body() | "verifier" => "my password"}))
             |> json_response(422)
  end

  test "refuses a second open session there", %{conn: conn} = c do
    conn |> as(c.person) |> post(base(c), Jason.encode!(body())) |> json_response(201)

    assert %{"error" => "already_open"} =
             conn
             |> as(c.person)
             |> post(base(c), Jason.encode!(body()))
             |> json_response(409)
  end

  # D-170: EHOS opens no data session on a database outside the installation.
  test "refuses a session on a database outside the installation, with where to ask instead",
       %{conn: conn} = c do
    outside = environment_fixture(%{type: "ephemeral"})

    Repo.insert!(%Binding{
      environment_id: outside.id,
      kind: "postgres",
      resource_id: resource_fixture(serves: nil, provider: "external").id,
      application_id: c.application.id,
      schema: "ehos_#{System.unique_integer([:positive])}",
      used_at: DateTime.utc_now(:second)
    })

    Hammox.expect(ClusterMock, :create_session, 0, fn _name, _spec -> :ok end)

    assert %{"error" => "outside_installation", "message" => message} =
             conn
             |> as(c.person)
             |> post(
               "/api/v1/applications/#{c.application.name}/environments/#{outside.name}/sessions",
               Jason.encode!(body())
             )
             |> json_response(409)

    schema = Ehos.Resources.schema_name(c.application.name, outside.name)

    assert message ==
             "The database of #{c.application.name} in #{outside.name} is outside the " <>
               "installation, and EHOS opens no data session there. Ask the administrator of " <>
               "that database to make a role of your own a member of #{schema}_read to read, " <>
               "or of #{schema}_write to write, through its provider."
  end

  test "refuses a session on an instance the chart no longer lists, with what to ask",
       %{conn: conn} = c do
    unlisted = environment_fixture(%{type: "ephemeral"})

    Repo.insert!(%Binding{
      environment_id: unlisted.id,
      kind: "postgres",
      resource_id: resource_fixture(serves: nil, listed: false).id,
      application_id: c.application.id,
      schema: "ehos_#{System.unique_integer([:positive])}",
      used_at: DateTime.utc_now(:second)
    })

    Hammox.expect(ClusterMock, :create_session, 0, fn _name, _spec -> :ok end)

    assert %{"error" => "not_listed", "message" => message} =
             conn
             |> as(c.person)
             |> post(
               "/api/v1/applications/#{c.application.name}/environments/#{unlisted.name}/sessions",
               Jason.encode!(body())
             )
             |> json_response(409)

    assert message ==
             "The chart no longer lists the database instance of #{c.application.name} in " <>
               "#{unlisted.name}, so EHOS opens no data session there. Ask the installation " <>
               "administrator to list it again under dataResources in the chart's values and " <>
               "upgrade EHOS."
  end

  describe "in production" do
    # D-203: the end of the role binding a session is held through sets the session's end.
    @describetag evidence: "D-203"

    setup c do
      production = environment_fixture(%{type: "production"})

      Repo.insert!(%Binding{
        environment_id: production.id,
        kind: "postgres",
        resource_id: resource_fixture(serves: nil).id,
        application_id: c.application.id,
        schema: "ehos_#{System.unique_integer([:positive])}",
        used_at: DateTime.utc_now(:second)
      })

      person = person_fixture()

      binding =
        bind_role(person, "ehos.data_reader", {:application, c.application.id, production.id})

      path =
        "/api/v1/applications/#{c.application.name}/environments/#{production.name}/sessions"

      %{production: production, reader: person, binding: binding, path: path}
    end

    test "says that the role binding's end sets the session's", %{conn: conn} = c do
      ends_in(c.binding, 1_800)

      assert %{"session" => %{"ends_with_role_binding" => true}} =
               conn
               |> as(c.reader)
               |> post(c.path, Jason.encode!(body()))
               |> json_response(201)
    end

    test "refuses a session whose role binding ends in less than a minute", %{conn: conn} = c do
      binding_end = ends_in(c.binding, 65)

      assert conn
             |> as(c.reader)
             |> post(c.path, Jason.encode!(body()))
             |> json_response(409) == %{
               "error" => "binding_ends",
               "message" =>
                 "Your role binding there ends at #{DateTime.to_iso8601(binding_end)}, in less " <>
                   "than a minute, so EHOS opens no data session. Ask a person who manages " <>
                   "role bindings there to extend it."
             }
    end
  end

  defp ends_in(binding, seconds) do
    binding_end = DateTime.add(DateTime.utc_now(:second), seconds, :second)
    binding |> Ecto.Changeset.change(expires_at: binding_end) |> Repo.update!()
    binding_end
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)

    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("content-type", "application/json")
  end

  defp base(c),
    do: "/api/v1/applications/#{c.application.name}/environments/#{c.staging.name}/sessions"

  defp body do
    salt = Base.encode64(String.duplicate("s", 16))
    key = Base.encode64(String.duplicate("k", 32))

    %{
      "level" => "read",
      "verifier" => "SCRAM-SHA-256$4096:#{salt}$#{key}:#{key}",
      "publicKey" => @public_key
    }
  end
end
