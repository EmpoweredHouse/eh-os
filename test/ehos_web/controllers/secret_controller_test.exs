defmodule EhosWeb.SecretControllerTest do
  # #503: an application's secrets through EHOS's API (D-99, D-103), by the functions the console
  # calls: set, list and delete, never a value back (FM-24), a value only in the body, and the
  # refusals.
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Cluster.SecretStore
  alias Ehos.Environments.Templates
  alias Ehos.Repo

  @moduletag evidence: "D-103"
  @moduletag :capture_log

  @value "the-value-nobody-reads-back"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator)
    application = Repo.get!(Ehos.Applications.Application, version.application_id)
    production = environment_fixture(%{type: "production"})
    {:ok, _} = Templates.create(Scope.for_person(administrator), %{"name" => "sandbox"})

    %{administrator: administrator, application: application, production: production}
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)

    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("content-type", "application/json")
  end

  defp openbao do
    {:ok, versions} = Agent.start_link(fn -> 0 end)

    Req.Test.stub(SecretStore, fn conn ->
      case {conn.method, conn.request_path} do
        {"POST", "/v1/auth/kubernetes/login"} ->
          Req.Test.json(conn, %{"auth" => %{"client_token" => "t"}})

        {"POST", "/v1/ehos/data/" <> _path} ->
          Req.Test.json(conn, %{
            "data" => %{"version" => Agent.get_and_update(versions, &{&1 + 1, &1 + 1})}
          })

        {"DELETE", "/v1/ehos/metadata/" <> _path} ->
          Plug.Conn.send_resp(conn, 204, "")
      end
    end)
  end

  defp base(c),
    do: "/api/v1/applications/#{c.application.name}/environments/#{c.production.name}/secrets"

  test "sets a secret, lists it without its value, rotates it and deletes it",
       %{conn: conn} = c do
    openbao()
    url = base(c)

    assert %{"secret" => %{"name" => "smtp_password", "version" => 1}} =
             conn
             |> as(c.administrator)
             |> put(url <> "/smtp_password", Jason.encode!(%{value: @value}))
             |> json_response(200)

    assert %{"secret" => %{"version" => 2}} =
             conn
             |> as(c.administrator)
             |> put(url <> "/smtp_password", Jason.encode!(%{value: "next"}))
             |> json_response(200)

    listed = conn |> as(c.administrator) |> get(url)
    assert get_resp_header(listed, "cache-control") == ["no-store"]
    body = json_response(listed, 200)

    assert %{"secrets" => [%{"name" => "smtp_password", "version" => 2, "versions" => [v2, v1]}]} =
             body

    assert {v2["version"], v1["version"]} == {2, 1}
    assert v1["set_by"] == c.administrator.email
    refute Jason.encode!(body) =~ @value

    assert %{"secret" => %{"name" => "smtp_password"}} =
             conn |> as(c.administrator) |> delete(url <> "/smtp_password") |> json_response(200)

    assert %{"secrets" => []} = conn |> as(c.administrator) |> get(url) |> json_response(200)
  end

  test "a template's default is set under the template's path", %{conn: conn} = c do
    openbao()
    url = "/api/v1/applications/#{c.application.name}/templates/sandbox/secrets"

    assert %{"secret" => %{"version" => 1}} =
             conn
             |> as(c.administrator)
             |> put(url <> "/smtp_password", Jason.encode!(%{value: @value}))
             |> json_response(200)

    assert %{"secrets" => [%{"name" => "smtp_password"}]} =
             conn |> as(c.administrator) |> get(url) |> json_response(200)
  end

  test "a value in the address is refused, and nothing is set", %{conn: conn} = c do
    Req.Test.stub(SecretStore, fn _conn -> flunk("OpenBao was asked") end)

    assert %{"error" => "value_in_query"} =
             conn
             |> as(c.administrator)
             |> put(base(c) <> "/smtp_password?value=" <> @value, "{}")
             |> json_response(400)
  end

  test "an invalid name or value is told with the rule", %{conn: conn} = c do
    assert %{"error" => "invalid", "fields" => %{"name" => [_rule]}} =
             conn
             |> as(c.administrator)
             |> put(base(c) <> "/DATABASE_URL", Jason.encode!(%{value: @value}))
             |> json_response(422)

    assert %{"error" => "invalid", "fields" => %{"value" => [_rule]}} =
             conn
             |> as(c.administrator)
             |> put(base(c) <> "/key", Jason.encode!(%{}))
             |> json_response(422)
  end

  test "someone who neither manages nor deploys the application is refused, and told what it needs",
       %{conn: conn} = c do
    stranger = person_fixture()

    assert %{"error" => "forbidden", "message" => message} =
             conn |> as(stranger) |> get(base(c)) |> json_response(403)

    # The page lists the secrets to whoever may deploy there as well.
    assert message ==
             "You cannot see the secrets of #{c.application.name} in environment " <>
               "#{c.production.name}. Ask a person who manages role bindings for a role that " <>
               "grants ehos.secret.manage or ehos.application.deploy there."

    # A template's secrets are the application's: its capability is held on the application.
    assert %{"message" => template} =
             conn
             |> as(stranger)
             |> get("/api/v1/applications/#{c.application.name}/templates/sandbox/secrets")
             |> json_response(403)

    assert template ==
             "You cannot see the secrets of #{c.application.name} for ephemeral environments. " <>
               "Ask a person who manages role bindings for a role that grants " <>
               "ehos.secret.manage or ehos.application.deploy on #{c.application.name}."

    # Setting one says the application page's sentence.
    assert %{"message" => set} =
             conn
             |> as(stranger)
             |> put(base(c) <> "/key", Jason.encode!(%{value: "v"}))
             |> json_response(403)

    assert set ==
             EhosWeb.ApplicationLive.secret_refusal(
               :forbidden,
               "key",
               c.application.name,
               {:environment, c.production.name}
             )
  end

  test "an unreachable store is 503 secrets_unavailable (FM-29)", %{conn: conn} = c do
    Req.Test.stub(SecretStore, &Req.Test.transport_error(&1, :econnrefused))

    assert %{"error" => "secrets_unavailable"} =
             conn
             |> as(c.administrator)
             |> put(base(c) <> "/key", Jason.encode!(%{value: @value}))
             |> json_response(503)
  end

  test "a crash while setting is 503 secrets_unavailable, and no log carries the value (#506)",
       %{conn: conn} = c do
    # The store raises with what it was sent, value included: a crash report of that exception
    # would carry it.
    Req.Test.stub(SecretStore, fn conn ->
      case conn.request_path do
        "/v1/auth/kubernetes/login" ->
          Req.Test.json(conn, %{"auth" => %{"client_token" => "t"}})

        _write ->
          {:ok, body, _conn} = Plug.Conn.read_body(conn)
          raise ArgumentError, "store crashed on #{body}"
      end
    end)

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        assert %{"error" => "secrets_unavailable"} =
                 conn
                 |> as(c.administrator)
                 |> put(base(c) <> "/key", Jason.encode!(%{value: @value}))
                 |> json_response(503)
      end)

    assert log =~ "Setting a secret failed: ArgumentError"
    refute log =~ @value
  end

  test "a secret that is none, or an application that is none, is 404", %{conn: conn} = c do
    assert %{"error" => "not_found"} =
             conn |> as(c.administrator) |> delete(base(c) <> "/nothing") |> json_response(404)

    assert %{"error" => "not_found"} =
             conn
             |> as(c.administrator)
             |> get("/api/v1/applications/nothing/environments/#{c.production.name}/secrets")
             |> json_response(404)
  end

  test "a secret a deployment resolves to is 409 in_use, naming the deployment",
       %{conn: conn} = c do
    openbao()
    url = base(c) <> "/key"
    conn |> as(c.administrator) |> put(url, Jason.encode!(%{value: @value})) |> json_response(200)
    path = "environments/#{c.production.name}/#{c.application.name}/key"

    deployment =
      Repo.insert!(%Ehos.Deployments.Deployment{
        application_id: c.application.id,
        environment_id: c.production.id,
        manifest_version_id:
          Repo.one!(from(v in Ehos.Applications.ManifestVersion, select: v.id, limit: 1)),
        image: "ghcr.io/x/y@sha256:" <> String.duplicate("a", 64),
        image_digest: "sha256:" <> String.duplicate("a", 64),
        manifest_digest: "sha256:" <> String.duplicate("b", 64),
        authority_digest: "sha256:" <> String.duplicate("c", 64),
        names: [],
        object: "x",
        state: :active,
        deployed_by_id: c.administrator.id,
        spec: %{"secrets" => [%{"name" => "key", "path" => path, "version" => 1}]}
      })

    assert %{"error" => "in_use", "deployments" => [id]} =
             conn |> as(c.administrator) |> delete(url) |> json_response(409)

    assert id == deployment.id
  end

  # D-98, #654: as a name that is none, so naming one tells nothing of whether it exists.
  test "an ephemeral environment of another application is 404 not_found",
       %{conn: conn} = c do
    openbao()
    other = Repo.insert!(%Ehos.Applications.Application{name: "other8"})
    template = Templates.get_template_by_name("sandbox")

    Repo.insert!(%Ehos.Environments.Environment{
      name: "other-pr-1",
      type: :ephemeral,
      application_id: other.id,
      template_id: template.id,
      created_by_id: c.administrator.id,
      expires_at: DateTime.add(DateTime.utc_now(:second), 3600)
    })

    assert %{"error" => "not_found"} =
             conn
             |> as(c.administrator)
             |> put(
               "/api/v1/applications/#{c.application.name}/environments/other-pr-1/secrets/key",
               Jason.encode!(%{value: @value})
             )
             |> json_response(404)

    assert %{"error" => "not_found"} =
             build_conn()
             |> as(c.administrator)
             |> get("/api/v1/applications/#{c.application.name}/environments/other-pr-1/secrets")
             |> json_response(404)
  end
end
