defmodule EhosWeb.Internal.RouterTest do
  use Ehos.DataCase, async: true

  import Plug.Test
  import Plug.Conn
  import Ehos.AccountsFixtures, only: [person_fixture: 0]
  import Ehos.AuthorityFixtures, only: [bind_role: 3, environment_fixture: 1]
  import Ehos.ResourcesFixtures, only: [resource_fixture: 1]

  alias Ehos.Applications.Application
  alias Ehos.DataAccess.{ClusterMock, ServiceAccountTokens, Session}
  alias Ehos.DataAccessFixtures
  alias Ehos.Repo
  alias EhosWeb.Internal.Router

  @audience "ehos-governance-internal"
  @account "system:serviceaccount:ehos-system:ehos-gateway"
  @mcp "system:serviceaccount:ehos-system:ehos-mcp"

  setup do
    tokens = :"tokens_#{System.unique_integer([:positive])}"
    start_supervised!({ServiceAccountTokens, name: tokens})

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

    opts = Router.init(audience: @audience, account: @account, mcp_account: @mcp, tokens: tokens)

    %{
      opts: opts,
      session: session,
      key: key,
      resource: resource,
      staging: staging,
      token: token()
    }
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
    assert {conn.status, JSON.decode!(conn.resp_body)} == {401, %{"refused" => "unauthenticated"}}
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

  describe "the two callers (D-214)" do
    @describetag evidence: "D-214"

    test "the mcp role's account is refused at the gateway's routes, before any work", c do
      mock_review_token(@mcp, 1)

      for path <- ["/internal/v1/tunnels", "/internal/v1/checks"] do
        conn = call(c, path, %{session: c.session.id, replica: "g-0"})

        assert {conn.status, JSON.decode!(conn.resp_body)} ==
                 {401, %{"refused" => "unauthenticated"}}
      end
    end

    test "the mcp role's account is refused at the gateway's routes written with encoded characters",
         c do
      mock_review_token(@mcp, 1)

      for path <- ["/internal/v1/%63hecks", "/internal/v1/%74unnels", "/internal/%76%31/checks"] do
        conn = call(c, path, %{session: c.session.id, replica: "g-0"})

        assert {conn.status, JSON.decode!(conn.resp_body)} ==
                 {401, %{"refused" => "unauthenticated"}}
      end
    end

    test "an assistant token presented by anyone but the mcp role is refused, the gateway's account included",
         c do
      mock_review_token(@account, 1)

      for path <- ["/internal/v1/assistants/exchange", "/internal/v1/assistants/view"] do
        conn = call(c, path, %{subject_token: "an-assistant-token", resource: "https://x"})

        assert {conn.status, JSON.decode!(conn.resp_body)} ==
                 {401, %{"refused" => "unauthenticated"}}
      end
    end

    test "the mcp role reaches the exchange and the view, which decide on the subject", c do
      mock_review_token(@mcp, 1)

      conn =
        call(c, "/internal/v1/assistants/exchange", %{
          subject_token: "not-an-assistant-token",
          resource: "https://x"
        })

      assert {conn.status, JSON.decode!(conn.resp_body)} == {400, %{"error" => "invalid_grant"}}

      conn = call(c, "/internal/v1/assistants/view", %{subject_token: "not-an-assistant-token"})
      assert {conn.status, JSON.decode!(conn.resp_body)} == {400, %{"error" => "invalid_grant"}}

      conn = call(c, "/internal/v1/assistants/view", %{})
      assert {conn.status, JSON.decode!(conn.resp_body)} == {400, %{"error" => "invalid_request"}}
    end

    test "an exchange past the bound of its person and client is answered 429 too_many_calls",
         c do
      mock_review_token(@mcp, 1)
      person = person_fixture()
      sign_in = Ecto.UUID.generate()

      Repo.insert!(%Ehos.SignInSessions.RefreshToken{
        token_hash: Ecto.UUID.generate(),
        family_id: sign_in,
        generation: 0,
        data: %{
          "client_id" => "mcp-inspector",
          "subject" => person.id,
          "auth_time" => System.os_time(:second)
        },
        expires_at: System.os_time(:second) + 86_400,
        issued_at: DateTime.utc_now(:second)
      })

      address = Ehos.Credentials.assistant_address(c.staging)

      {:ok, issued} =
        Ehos.Credentials.issue_for_assistant(
          person,
          "mcp-inspector",
          ["ehos.mcp.read"],
          sign_in,
          {address, c.staging}
        )

      Ehos.RateLimits.stub_hits(%{
        "assistant_exchange.granted:person:#{person.id}:client:mcp-inspector" => {:deny, 1_000}
      })

      conn =
        call(c, "/internal/v1/assistants/exchange", %{
          subject_token: issued.token,
          resource: address
        })

      assert {conn.status, JSON.decode!(conn.resp_body)} == {429, %{"error" => "too_many_calls"}}
    end

    test "with no mcp account named, the exchange admits no one", c do
      mock_review_token(@mcp, 1)
      c = %{c | opts: Router.init(Keyword.delete(c.opts, :mcp_account))}

      conn = call(c, "/internal/v1/assistants/exchange", %{})
      assert conn.status == 401
    end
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
