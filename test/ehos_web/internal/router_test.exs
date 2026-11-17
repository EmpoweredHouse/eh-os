defmodule EhosWeb.Internal.RouterTest do
  use Ehos.DataCase, async: true

  import Plug.Test
  import Plug.Conn
  import Ehos.AccountsFixtures, only: [person_fixture: 0]
  import Ehos.AuthorityFixtures, only: [bind_role: 3, environment_fixture: 1]
  import Ehos.ResourcesFixtures, only: [resource_fixture: 1]

  alias Ehos.Applications.Application
  alias Ehos.DataAccess.{ClusterMock, GatewayTokens, Session}
  alias Ehos.DataAccessFixtures
  alias Ehos.Repo
  alias EhosWeb.Internal.Router

  @audience "ehos-governance-internal"
  @account "system:serviceaccount:ehos-system:ehos-gateway"

  setup do
    tokens = :"tokens_#{System.unique_integer([:positive])}"
    start_supervised!({GatewayTokens, name: tokens})

    application = Repo.insert!(%Application{name: "ledger#{System.unique_integer([:positive])}"})
    staging = environment_fixture(%{type: "ephemeral"})
    resource = resource_fixture(serves: nil)
    person = person_fixture()
    bind_role(person, "ehos.data_reader", {:application, application.id, staging.id})
    key = DataAccessFixtures.session_key()
    now = DateTime.utc_now()

    session =
      Repo.insert!(%Session{
        person_id: person.id,
        application_id: application.id,
        environment_id: staging.id,
        resource_id: resource.id,
        level: :read,
        role: "ehos_s_" <> String.pad_leading("#{System.unique_integer([:positive])}", 20, "0"),
        verifier: "SCRAM-SHA-256$x",
        public_key: key.public_key,
        opened_at: now,
        applied_at: now,
        expires_at: DateTime.add(now, 3_600, :second)
      })

    opts = Router.init(audience: @audience, account: @account, tokens: tokens)
    %{opts: opts, session: session, key: key, resource: resource, token: token()}
  end

  test "resolves a tunnel for the gateway's token, reviewing the token once", c do
    mock_review_token(@account, 1)

    body = %{
      session: c.session.id,
      key: c.key.fingerprint,
      replica: "g-0",
      tunnel: Ecto.UUID.generate()
    }

    conn = call(c, "/internal/v1/tunnels", body)

    assert {conn.status, JSON.decode!(conn.resp_body)} ==
             {200,
              %{
                "target" => %{"host" => "#{c.resource.name}-rw.ehos-data.svc", "port" => 5432},
                "expiresAt" => DateTime.to_iso8601(c.session.expires_at)
              }}

    conn =
      call(c, "/internal/v1/checks", %{
        replica: "g-0",
        asOf: DateTime.utc_now(),
        open: [],
        closed: []
      })

    assert {conn.status, JSON.decode!(conn.resp_body)} ==
             {200, %{"close" => [], "acknowledged" => []}}
  end

  test "answers each refusal with its word", c do
    mock_review_token(@account, 1)
    other = DataAccessFixtures.session_key()

    body = %{
      session: c.session.id,
      key: other.fingerprint,
      replica: "g-0",
      tunnel: Ecto.UUID.generate()
    }

    conn = call(c, "/internal/v1/tunnels", body)
    assert {conn.status, JSON.decode!(conn.resp_body)} == {403, %{"refused" => "refused"}}

    Repo.update!(
      Ecto.Changeset.change(c.session,
        ended_at: DateTime.utc_now(),
        end_reason: :ended,
        verifier: nil
      )
    )

    conn = call(c, "/internal/v1/tunnels", %{body | key: c.key.fingerprint})

    assert {conn.status, JSON.decode!(conn.resp_body)} ==
             {409, %{"refused" => "ended", "endReason" => "ended"}}

    conn = call(c, "/internal/v1/checks", %{replica: "g-0"})
    assert {conn.status, JSON.decode!(conn.resp_body)} == {400, %{"refused" => "invalid"}}

    conn = call(c, "/internal/v1/elsewhere", %{})
    assert {conn.status, JSON.decode!(conn.resp_body)} == {404, %{"refused" => "not_found"}}
  end

  test "refuses a request without the gateway's token before anything else", c do
    mock_review_token("system:serviceaccount:ehos-system:ehos-governance", 1)

    conn =
      call(c, "/internal/v1/checks", %{
        replica: "g-0",
        asOf: DateTime.utc_now(),
        open: [],
        closed: []
      })

    assert {conn.status, JSON.decode!(conn.resp_body)} == {401, %{"refused" => "unauthenticated"}}

    conn = :post |> conn("/internal/v1/checks", "{}") |> Router.call(c.opts)
    assert conn.status == 401
  end

  defp call(c, path, body) do
    :post
    |> conn(path, JSON.encode!(body))
    |> put_req_header("content-type", "application/json")
    |> put_req_header("authorization", "Bearer " <> c.token)
    |> Router.call(c.opts)
  end

  # A token that expires in an hour, as a projected one does; only its expiry is read here.
  defp token do
    payload =
      Base.url_encode64(JSON.encode!(%{exp: System.os_time(:second) + 3_600}), padding: false)

    "e30." <> payload <> ".c2ln"
  end

  defp mock_review_token(account, times) do
    Hammox.expect(ClusterMock, :review_token, times, fn _token, @audience -> {:ok, account} end)
  end
end
