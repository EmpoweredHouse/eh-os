defmodule EhosWeb.Internal.RouterTest do
  use Ehos.DataCase, async: true

  import Plug.Test
  import Plug.Conn
  import Ehos.AccountsFixtures, only: [person_fixture: 0]
  import Ehos.AuthorityFixtures, only: [bind_role: 3, environment_fixture: 1]
  import Ehos.ResourcesFixtures, only: [resource_fixture: 1]

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Credentials
  alias Ehos.DataAccess.{ClusterMock, ServiceAccountTokens, Session}
  alias Ehos.DataAccessFixtures
  alias Ehos.DomainFeedFixtures
  alias Ehos.EiRecipientsFixtures
  alias Ehos.Repo
  alias EhosWeb.Internal.Router

  @audience "ehos-governance-internal"
  @account "system:serviceaccount:ehos-system:ehos-gateway"
  @mcp "system:serviceaccount:ehos-system:ehos-mcp"
  @ei "system:serviceaccount:ehos-system:ehos-ei"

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

    opts =
      Router.init(
        audience: @audience,
        account: @account,
        mcp_account: @mcp,
        ei_account: @ei,
        tokens: tokens
      )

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

    test "with no mcp account named, the exchange admits no one", c do
      mock_review_token(@mcp, 1)
      c = %{c | opts: Router.init(Keyword.delete(c.opts, :mcp_account))}

      conn = call(c, "/internal/v1/assistants/exchange", %{})
      assert conn.status == 401
    end
  end

  describe "the ei role's route" do
    @describetag evidence: "D-EI"

    test "is the ei role's alone: the gateway's and mcp's accounts are refused there", c do
      for account <- [@account, @mcp], route <- ["catalog", "read"] do
        mock_review_token(account, 1)
        conn = call(c, "/internal/v1/ei/" <> route, %{subjectToken: "a-token"})

        assert {conn.status, JSON.decode!(conn.resp_body)} ==
                 {401, %{"refused" => "unauthenticated"}}
      end
    end

    test "the ei role's account is refused at the gateway's and mcp's routes", c do
      mock_review_token(@ei, 1)

      for path <- [
            "/internal/v1/tunnels",
            "/internal/v1/checks",
            "/internal/v1/assistants/exchange",
            "/internal/v1/assistants/view"
          ] do
        conn = call(c, path, %{session: c.session.id, replica: "g-0"})

        assert {conn.status, JSON.decode!(conn.resp_body)} ==
                 {401, %{"refused" => "unauthenticated"}}
      end
    end

    test "the ei role reaches it, and its refusals say what occurred", c do
      mock_review_token(@ei, 1)

      conn = call(c, "/internal/v1/ei/catalog", %{subjectToken: "a-token"})

      assert {conn.status, JSON.decode!(conn.resp_body)} ==
               {400,
                %{"error" => "invalid_request", "message" => "The request is not one EHOS reads."}}

      conn =
        call(c, "/internal/v1/ei/catalog", %{
          subjectToken: "not-a-credential",
          keyFingerprint: String.duplicate("a", 64)
        })

      assert {conn.status, JSON.decode!(conn.resp_body)["error"]} == {401, "invalid_token"}
    end

    test "answers the recipient's read, and each refusal with its status", c do
      mock_review_token(@ei, 1)
      EiRecipientsFixtures.stub_ei_address()
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator", :platform)
      admin = Scope.for_person(administrator)
      file = EiRecipientsFixtures.ei_recipient_fixture(admin)

      {:ok, issued} =
        Credentials.issue_for_recipient(
          %{id: file.recipient_id},
          "recipient:" <> file.recipient_id,
          file.private_jwk["kid"],
          EiRecipientsFixtures.ei_address()
        )

      body = %{subjectToken: issued.token, keyFingerprint: String.duplicate("c3", 32)}

      recipient = %{
        "id" => file.recipient_id,
        "name" => file.recipient_name,
        "pseudonymGeneration" => 1
      }

      conn = call(c, "/internal/v1/ei/catalog", body)
      assert conn.status == 200

      assert %{"recipient" => ^recipient, "answer" => %{"recipient" => ^recipient}} =
               JSON.decode!(conn.resp_body)

      conn =
        call(
          c,
          "/internal/v1/ei/catalog",
          Map.merge(body, %{environment: "production", application: "ledger"})
        )

      assert {conn.status, JSON.decode!(conn.resp_body)["error"]} == {404, "not_exported"}

      asked = %{kind: "rows", environment: "production", application: "ledger", view: "entries"}
      conn = call(c, "/internal/v1/ei/read", Map.merge(body, Map.put(asked, :first, true)))
      assert {conn.status, JSON.decode!(conn.resp_body)["error"]} == {404, "not_exported"}

      conn =
        call(
          c,
          "/internal/v1/ei/read",
          Map.merge(body, Map.merge(asked, %{first: false, since: "2026-12-22T09:10:00Z"}))
        )

      assert {conn.status, JSON.decode!(conn.resp_body)["error"]} == {400, "invalid_request"}

      conn =
        call(c, "/internal/v1/ei/catalog", %{body | keyFingerprint: String.duplicate("d4", 32)})

      assert {conn.status, JSON.decode!(conn.resp_body)["error"]} ==
               {409, "pseudonym_key_changed"}

      Ehos.RateLimits.stub_hits(%{("ei_reads:" <> file.recipient_id) => {:deny, 20_000}})
      conn = call(c, "/internal/v1/ei/catalog", body)

      assert {conn.status, JSON.decode!(conn.resp_body)} ==
               {429,
                %{
                  "error" => "rate_limited",
                  "message" => "This recipient read too often. Read again in 20 seconds.",
                  "retryAfter" => 20
                }}
    end

    test "documents of a view that is not a document view are 404 not_a_document", c do
      mock_review_token(@ei, 1)
      {administrator, body} = recipient_body()
      feed = DomainFeedFixtures.feed(administrator)
      document = Ehos.EiExportFixtures.export_document(%{"application" => feed.application})

      {:ok, kept} =
        Ehos.EiExport.read(Ehos.EiExportFixtures.export_bytes(document), feed.application)

      feed
      |> DomainFeedFixtures.deployment([])
      |> Ecto.Changeset.change(
        ei_export_document_id: Ehos.EiExport.keep(feed.application_id, kept)
      )
      |> Repo.update!()

      asked = %{
        kind: "documents",
        environment: feed.environment,
        application: feed.application,
        view: "entries",
        first: true
      }

      conn = call(c, "/internal/v1/ei/read", Map.merge(body, asked))

      assert {conn.status, JSON.decode!(conn.resp_body)["error"]} == {404, "not_a_document"}
    end

    test "the feed and the whole description answer the recipient, each refusal with its status",
         c do
      mock_review_token(@ei, 1)
      {administrator, body} = recipient_body()
      feed = DomainFeedFixtures.feed(administrator)
      first = DomainFeedFixtures.activated(feed, [DomainFeedFixtures.graph(feed, "Bookkeeping")])
      assert Ehos.DomainFeed.render_next() == {:rendered, :item}
      DomainFeedFixtures.exports(feed, first.deployment_id)
      item = DomainFeedFixtures.item(feed, first)
      named = Map.merge(body, %{environment: feed.environment, application: feed.application})

      conn = call(c, "/internal/v1/ei/feed", Map.merge(named, %{after: nil, limit: 10}))
      assert conn.status == 200

      assert %{"answer" => %{"items" => [%{"item" => ^item}]} = page} =
               JSON.decode!(conn.resp_body)

      DomainFeedFixtures.assert_described(page, "FeedPage")

      conn = call(c, "/internal/v1/ei/current", named)
      assert conn.status == 200
      assert %{"answer" => %{"item" => ^item} = current} = JSON.decode!(conn.resp_body)
      DomainFeedFixtures.assert_described(current, "CurrentDocument")

      restored = "#{feed.environment}/#{feed.application}/#{Ecto.UUID.generate()}"

      for {path, asked, refused} <- [
            {"feed", %{after: restored, limit: 10}, {409, "unknown_item"}},
            {"feed", %{after: nil, limit: 51}, {400, "invalid_request"}},
            {"feed", %{after: "not/an/item", limit: 10}, {400, "invalid_request"}},
            {"feed", %{environment: "staging", after: nil, limit: 10}, {404, "not_exported"}},
            {"current", %{application: "nothing"}, {404, "not_exported"}}
          ] do
        conn = call(c, "/internal/v1/ei/" <> path, Map.merge(named, asked))
        assert {conn.status, JSON.decode!(conn.resp_body)["error"]} == refused, inspect(asked)
      end

      unrendered = DomainFeedFixtures.feed(administrator)
      active = DomainFeedFixtures.deployment(unrendered, [])
      DomainFeedFixtures.exports(unrendered, active.id)

      conn =
        call(c, "/internal/v1/ei/current", %{
          named
          | environment: unrendered.environment,
            application: unrendered.application
        })

      assert {conn.status, JSON.decode!(conn.resp_body)["error"]} == {404, "no_document"}
    end

    test "with no ei account named, it admits no one", c do
      mock_review_token(@ei, 1)
      c = %{c | opts: Router.init(Keyword.delete(c.opts, :ei_account))}

      conn = call(c, "/internal/v1/ei/catalog", %{})
      assert conn.status == 401
    end
  end

  # An administrator, and the body of a read by a recipient whose credential EHOS issued.
  defp recipient_body do
    EiRecipientsFixtures.stub_ei_address()
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator", :platform)
    file = EiRecipientsFixtures.ei_recipient_fixture(Scope.for_person(administrator))

    {:ok, issued} =
      Credentials.issue_for_recipient(
        %{id: file.recipient_id},
        "recipient:" <> file.recipient_id,
        file.private_jwk["kid"],
        EiRecipientsFixtures.ei_address()
      )

    {administrator, %{subjectToken: issued.token, keyFingerprint: String.duplicate("c3", 32)}}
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
