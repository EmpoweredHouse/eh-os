defmodule EhosWeb.SignIn.AssistantTest do
  # D-214: an AI assistant as a public client of the provider, through the built-in `mcp-inspector`
  # client: the two scopes, the consent page, the assistant token, and the client turned off.
  use EhosWeb.ConnCase, async: true, group: :office_application

  import EhosWeb.PlainPage
  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Hammox

  alias Attesto.Secret
  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Audit.Event
  alias Ehos.DataAccess.{ClusterMock, ServiceAccountTokens}
  alias Ehos.Deployments
  alias Ehos.Environments.Environment
  alias Ehos.Repo
  alias Ehos.SignIn
  alias Ehos.SignIn.{AssistantExchange, ClientsMock, PersonExchange, SettingsMock}
  alias Ehos.SignInSessions.RefreshToken
  alias EhosWeb.Internal

  @moduletag evidence: "D-214"

  @verifier String.duplicate("m", 43)
  @redirect "http://127.0.0.1:6274/oauth/callback"
  # D-215: the environment the sign-ins of this module consent for, an ephemeral one, which
  # `mcp-inspector` may reach. Named, since its address is what the tests compare; this module's
  # tests run one at a time, and no other names it.
  @environment "assistant-sign-in"
  @mcp "https://mcp.ehos.test/assistant-sign-in"
  @read "ehos.mcp.read"
  @both "ehos.mcp.read ehos.mcp.write"

  setup do
    mock_fetch(%{})
    mock_inspector(true)

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    production = environment_fixture(%{name: @environment})
    version = submit_manifest!(administrator)
    {:ok, _} = put_in_force(admin, version, production)
    name = Repo.get!(Application, version.application_id).name

    grace = person_fixture()
    bind_role(grace, "office.accountant", {:application, version.application_id, production.id})

    %{
      grace: grace,
      environment: production,
      own_address: Deployments.web_address(name, production.name)
    }
  end

  ## Signing in

  describe "signing in" do
    test "a person consents to read, and the inspector gets an assistant token for the mcp role",
         %{grace: grace} do
      body = signed_in(grace, "read")

      token = claims(body["access_token"])
      assert token["aud"] == @mcp
      assert token["sub"] == grace.id
      assert token["cap"] == []
      assert token["client_id"] == "mcp-inspector"
      assert token["scope"] == @read
      assert token["exp"] - token["iat"] == 600

      assert body["scope"] == @read
      assert is_binary(body["refresh_token"])
      refute Map.has_key?(body, "id_token")
    end

    test "the assistant token names its sign-in, the same after each refresh", %{grace: grace} do
      body = signed_in(grace, "read")
      sign_in = row(body["refresh_token"]).family_id

      assert claims(body["access_token"])["ehos_sign_in"] == sign_in

      renewed = body["refresh_token"] |> refresh() |> json_response(200)
      assert claims(renewed["access_token"])["ehos_sign_in"] == sign_in
    end

    test "consent to read and change grants both scopes", %{grace: grace} do
      assert %{"scope" => @both} = signed_in(grace, "write")
    end

    test "the consent page offers read first, and write only when the request asks for it",
         %{grace: grace} do
      asked_both = grace |> signed_in_for_inspector() |> authorize()
      assert html_response(asked_both, 200) =~ "sign-in-consent"
      assert html_response(asked_both, 200) =~ "sign-in-consent-write"
      assert html_response(asked_both, 200) =~ "A program on this computer asks to sign in as you"

      asked_read =
        grace |> signed_in_for_inspector(%{"scope" => @read}) |> authorize(%{"scope" => @read})

      refute html_response(asked_read, 200) =~ "sign-in-consent-write"

      # Answering write to a request for read alone grants read alone.
      url = asked_read |> answer("write") |> redirected_to(302)
      assert %{"code" => code} = query(url)
      assert %{"scope" => @read} = code |> exchange() |> json_response(200)
    end

    test "a request that names no mcp scope asks for read", %{grace: grace} do
      conn =
        grace
        |> signed_in_for_inspector(%{"scope" => "openid"})
        |> authorize(%{"scope" => "openid"})

      refute html_response(conn, 200) =~ "sign-in-consent-write"
      %{"code" => code} = conn |> answer("read") |> redirected_to(302) |> query()
      assert %{"scope" => @read} = code |> exchange() |> json_response(200)
    end

    test "a person who does not allow it sends the inspector access_denied", %{grace: grace} do
      url =
        grace |> signed_in_for_inspector() |> authorize() |> answer("deny") |> redirected_to(302)

      assert query(url) == %{
               "error" => "access_denied",
               "error_description" => "the person did not consent",
               "iss" => "https://ehos.test",
               "state" => "the-state"
             }
    end

    test "consent is asked at every sign-in, never remembered", %{grace: grace} do
      _first = signed_in(grace, "write")

      conn = grace |> signed_in_for_inspector() |> authorize()
      assert html_response(conn, 200) =~ "sign-in-consent"
    end

    test "an answer posted without a page that asked is refused on EHOS's page", %{grace: grace} do
      conn =
        build_conn()
        |> log_in_person(grace)
        |> post("/oauth/authorize/consent", %{"answer" => "write", "request" => "any"})

      assert html_response(conn, 400) =~ "EHOS has no sign-in for you to allow"
    end

    test "an answer on an older page is refused once another request asked", %{grace: grace} do
      older = digest(request())
      newer = %{"state" => "another-state"}
      shown = grace |> signed_in_for_inspector(newer) |> authorize(newer)
      assert html_response(shown, 200) =~ "sign-in-consent"

      conn =
        shown
        |> recycle()
        |> post("/oauth/authorize/consent", %{"answer" => "write", "request" => older})

      assert html_response(conn, 400) =~ "EHOS has no sign-in for you to allow"

      # The newer page's answer still counts.
      answered =
        conn
        |> recycle()
        |> post("/oauth/authorize/consent", %{
          "answer" => "read",
          "request" => digest(request(newer))
        })

      assert redirected_to(answered, 303) =~ "/oauth/authorize/continue?"
    end

    test "a password typed on the log-in page leads to the consent page and on to a code, and a wrong one does not" do
      person = person_fixture() |> set_password()
      sent = build_conn() |> log_in_person(person) |> authorize()
      assert redirected_to(sent) == ~p"/people/log-in"

      wrong =
        sent
        |> recycle()
        |> post(~p"/people/log-in", %{
          "person" => %{"email" => person.email, "password" => "not the password"}
        })

      refute get_session(wrong, :signed_in_for)

      logged_in =
        sent
        |> recycle()
        |> post(~p"/people/log-in", %{
          "person" => %{"email" => person.email, "password" => valid_person_password()}
        })

      assert %{"client_id" => "mcp-inspector"} = get_session(logged_in, :signed_in_for)
      "/oauth/authorize/continue?" <> query = redirected_to(logged_in)

      shown = logged_in |> recycle() |> get("/oauth/authorize?" <> query)
      assert html_response(shown, 200) =~ "sign-in-consent"

      # The password set signed the person's terminals out before this log-in: the code follows.
      assert %{"code" => _code} = shown |> answer("read") |> redirected_to(302) |> query()
    end

    test "an answer counts for the request that asked, not for another", %{grace: grace} do
      answered =
        grace |> signed_in_for_inspector() |> authorize() |> post_answer("read")

      assert redirected_to(answered, 303) =~ "/oauth/authorize/continue?"

      other = answered |> recycle() |> authorize(%{"state" => "another-state"})
      assert redirected_to(other) == ~p"/people/log-in"
    end

    test "is admitted from the inspector's callback on any loopback port and address",
         %{grace: grace} do
      for redirect <- [
            "http://127.0.0.1:6274/oauth/callback",
            "http://127.0.0.1:6276/oauth/callback",
            "http://[::1]:40000/oauth/callback"
          ] do
        extra = %{"redirect_uri" => redirect}

        url =
          grace
          |> signed_in_for_inspector(extra)
          |> authorize(extra)
          |> answer("read")
          |> redirected_to(302)

        assert String.starts_with?(url, redirect <> "?"), redirect
        assert %{"code" => _code} = query(url)
      end
    end

    test "is refused, without redirecting, from another path, host or scheme", %{grace: grace} do
      for redirect <- [
            "http://127.0.0.1:6274/callback",
            "http://127.0.0.1:6274/oauth/callback/x",
            "http://localhost:6274/oauth/callback",
            "http://127.0.0.2:6274/oauth/callback",
            "https://127.0.0.1:6274/oauth/callback",
            "http://127.0.0.1/oauth/callback"
          ] do
        extra = %{"redirect_uri" => redirect}
        conn = grace |> signed_in_for_inspector(extra) |> authorize(extra)

        assert html_response(conn, 400) =~ "does not return to its application", redirect
      end
    end

    test "a sign-in begun drops an assistant's consent still asked", %{grace: grace} do
      shown = grace |> signed_in_for_inspector() |> authorize()
      assert get_session(shown, :consent_for)

      sent = shown |> recycle() |> authorize(%{"state" => "another-state"})
      assert redirected_to(sent) == ~p"/people/log-in"
      refute get_session(sent, :consent_for)
    end

    test "a person signed in to the console enters their password again", %{grace: grace} do
      conn = build_conn() |> log_in_person(grace) |> authorize()

      assert redirected_to(conn) == ~p"/people/log-in"
      assert %{"client_id" => "mcp-inspector"} = get_session(conn, :sign_in)
    end

    test "the log-in page says which local port asks, and lets someone signed in cancel it",
         %{grace: grace} do
      sent = build_conn() |> log_in_person(grace) |> authorize()
      assert redirected_to(sent) == ~p"/people/log-in"

      lv = sent |> recycle() |> open_page(~p"/people/log-in")

      notice =
        page_text(lv, "#inspector-sign-in")

      assert notice =~ "port 6274"
      assert on_page?(lv, "#terminal-needs-password")

      cancelled = sent |> recycle() |> delete(~p"/people/log-in/sign-in")
      assert redirected_to(cancelled) == ~p"/"
      refute get_session(cancelled, :person_return_to)
      refute get_session(cancelled, :sign_in)
    end

    test "prompt=none is refused, so no page gets a code silently", %{grace: grace} do
      extra = %{"prompt" => "none"}
      url = grace |> signed_in_for_inspector(extra) |> authorize(extra) |> redirected_to(302)

      assert query(url)["error"] == "login_required"
    end

    test "the sign-in is recorded with its scopes, as a loopback one", %{grace: grace} do
      _signed_in = signed_in(grace, "write")

      assert [%Event{outcome: :allowed, details: details}] =
               Repo.all(from e in Event, where: e.action == "sign_in.authorize")

      assert %{"client_id" => "mcp-inspector", "scope" => @both, "loopback" => true} = details
    end
  end

  describe "the two scopes" do
    test "write without read is refused at authorization", %{grace: grace} do
      extra = %{"scope" => "ehos.mcp.write"}
      url = grace |> signed_in_for_inspector(extra) |> authorize(extra) |> redirected_to(302)

      assert query(url) == %{
               "error" => "invalid_scope",
               "error_description" => "ehos.mcp.write needs ehos.mcp.read",
               "iss" => "https://ehos.test",
               "state" => "the-state"
             }
    end

    test "a refresh that narrows to write without read is refused, and the token kept",
         %{grace: grace} do
      %{"refresh_token" => refresh_token} = signed_in(grace, "write")

      assert refresh(refresh_token, %{"scope" => "ehos.mcp.write"}) |> json_response(400) == %{
               "error" => "invalid_scope",
               "error_description" =>
                 "a renewal asks for none beyond the sign-in's scopes, and for write only with read"
             }

      assert %{"scope" => @read} =
               refresh(refresh_token, %{"scope" => @read}) |> json_response(200)
    end

    test "a refresh naming a scope the sign-in was not granted, or none, is refused",
         %{grace: grace} do
      %{"refresh_token" => refresh_token} = signed_in(grace, "write")

      for scope <- ["openid", "ehos.mcp.read other", ""] do
        assert %{"error" => "invalid_scope"} =
                 refresh(refresh_token, %{"scope" => scope}) |> json_response(400),
               scope
      end

      assert %{"scope" => @both} = refresh(refresh_token) |> json_response(200)
    end

    test "a refresh may not widen read to write", %{grace: grace} do
      %{"refresh_token" => refresh_token} = signed_in(grace, "read")

      assert %{"error" => "invalid_scope"} =
               refresh(refresh_token, %{"scope" => @both}) |> json_response(400)
    end

    test "a refresh naming no scope keeps the sign-in's", %{grace: grace} do
      %{"refresh_token" => refresh_token} = signed_in(grace, "write")

      body = refresh(refresh_token) |> json_response(200)
      assert body["scope"] == @both
      assert claims(body["access_token"])["aud"] == @mcp
      refute Map.has_key?(body, "id_token")
    end
  end

  describe "the target" do
    test "an authorization request naming an application's address or EHOS's API is refused, recorded",
         %{grace: grace, own_address: address} do
      for resource <- [address, "https://ehos.test"] do
        extra = %{"resource" => resource}
        url = grace |> signed_in_for_inspector(extra) |> authorize(extra) |> redirected_to(302)

        assert query(url)["error"] == "invalid_target", resource
      end

      assert length(refusals("sign_in.authorize", "invalid_target")) == 2
    end

    test "naming the mcp role's address is admitted", %{grace: grace} do
      extra = %{"resource" => @mcp}

      url =
        grace
        |> signed_in_for_inspector(extra)
        |> authorize(extra)
        |> answer("read")
        |> redirected_to(302)

      assert %{"code" => code} = query(url)

      assert %{"access_token" => _} =
               code |> exchange(%{"resource" => @mcp}) |> json_response(200)
    end

    test "a token request naming an application's address or EHOS's API is refused, recorded",
         %{grace: grace, own_address: address} do
      # A code is claimed before its resource is checked, so each resource takes a code of its own.
      for resource <- [address, "https://ehos.test"] do
        assert %{"error" => "invalid_target"} =
                 grace
                 |> code("read")
                 |> exchange(%{"resource" => resource})
                 |> json_response(400),
               resource
      end

      %{"refresh_token" => refresh_token} = signed_in(grace, "read")

      for resource <- [address, "https://ehos.test"] do
        assert %{"error" => "invalid_target"} =
                 refresh(refresh_token, %{"resource" => resource}) |> json_response(400)
      end

      assert length(refusals("credential.issue", "invalid_target")) == 4
      assert %{"access_token" => _} = refresh(refresh_token) |> json_response(200)
    end
  end

  describe "the environment (D-215)" do
    @describetag evidence: "D-215"

    test "the consent page names the environment, and the token is for its address and id",
         %{grace: grace, environment: environment} do
      conn = grace |> signed_in_for_inspector() |> authorize()
      assert html_response(conn, 200) =~ ~s(data-environment="#{@environment}")

      body = conn |> answer("read") |> redirected_to(302) |> query() |> Map.fetch!("code")
      token = body |> exchange() |> json_response(200) |> Map.fetch!("access_token") |> claims()

      assert token["aud"] == @mcp
      assert token["ehos_environment_id"] == environment.id
    end

    test "a code or a refresh naming another address is refused and recorded; none, or the address in capitals, gets the consented one",
         %{grace: grace} do
      elsewhere = environment_fixture()

      others = [
        "https://mcp.ehos.test/",
        "https://mcp.ehos.test/#{elsewhere.name}",
        "https://mcp.ehos.test/nowhere"
      ]

      for resource <- others do
        assert %{"error" => "invalid_target"} =
                 grace
                 |> code("read")
                 |> exchange(%{"resource" => resource})
                 |> json_response(400),
               resource
      end

      %{"refresh_token" => refresh_token} = signed_in(grace, "read")

      for resource <- others do
        assert %{"error" => "invalid_target"} =
                 refresh(refresh_token, %{"resource" => resource}) |> json_response(400),
               resource
      end

      assert length(refusals("credential.issue", "invalid_target")) == 6

      Enum.reduce(
        [%{}, %{"resource" => "HTTPS://MCP.EHOS.TEST/#{@environment}"}],
        refresh_token,
        fn extra, presented ->
          body = refresh(presented, extra) |> json_response(200)
          assert claims(body["access_token"])["aud"] == @mcp
          body["refresh_token"]
        end
      )
    end

    test "an authorization request for an address that names no environment is refused and recorded",
         %{grace: grace} do
      refused = [
        "https://mcp.ehos.test:443/#{@environment}",
        "https://mcp.ehos.test/#{@environment}/",
        "https://mcp.ehos.test/#{@environment}?a=b",
        "https://mcp.ehos.test/#{@environment}#top",
        "https://grace@mcp.ehos.test/#{@environment}",
        "https://mcp.ehos.test/assistant%2Dsign-in",
        "https://mcp.ehos.test/#{@environment}/tools",
        "http://mcp.ehos.test/#{@environment}",
        "https://mcp.ehos.test/nowhere"
      ]

      for resource <- refused do
        extra = %{"resource" => resource}
        url = grace |> signed_in_for_inspector(extra) |> authorize(extra) |> redirected_to(302)
        assert query(url)["error"] == "invalid_target", resource
      end

      # attesto refuses a fragment itself, before EHOS reads the address (RFC 8707 §2).
      assert length(refusals("sign_in.authorize", "invalid_target")) == length(refused) - 1
    end

    test "mcp-inspector is refused for a production environment at authorization and at refresh",
         %{grace: grace} do
      _production = environment_fixture(%{name: "production", type: "production"})
      named = environment_fixture(%{type: "production"})

      for resource <- ["https://mcp.ehos.test/", "https://mcp.ehos.test/#{named.name}"] do
        extra = %{"resource" => resource}
        url = grace |> signed_in_for_inspector(extra) |> authorize(extra) |> redirected_to(302)
        assert query(url)["error"] == "invalid_target", resource
      end

      assert length(refusals("sign_in.authorize", "production")) == 2

      # A sign-in made before each sign-in kept its environment was consented for the root, which is
      # production's.
      %{"refresh_token" => refresh_token} = signed_in(grace, "read")
      before_environments(refresh_token)

      assert %{"error" => "invalid_target"} = refresh(refresh_token) |> json_response(400)
      assert [_refused] = refusals("credential.issue", "production")
    end

    test "a refusal for production before anyone signs in is recorded within D-145's bound for the client" do
      _production = environment_fixture(%{name: "production", type: "production"})

      Ehos.RateLimits.stub_hits(%{
        "sign_in.authorize_refused_in_decision:client:mcp-inspector" => {:deny, 1_000}
      })

      url =
        build_conn()
        |> authorize(%{"resource" => "https://mcp.ehos.test/"})
        |> redirected_to(302)

      assert query(url)["error"] == "invalid_target"
      assert refusals("sign_in.authorize", "production") == []
    end

    test "a refusal for an address no client may reach is counted apart from one for production" do
      _production = environment_fixture(%{name: "production", type: "production"})
      Ehos.RateLimits.stub_hits()

      for resource <- ["https://mcp.ehos.test/", "https://elsewhere.ehos.test"] do
        build_conn() |> authorize(%{"resource" => resource}) |> redirected_to(302)
      end

      assert_received {:hit, "sign_in.authorize_refused_in_decision:client:mcp-inspector",
                       _window, _limit, _increment}

      assert_received {:hit, "sign_in.authorize_refused_in_decision:client:mcp-inspector:target",
                       _window, _limit, _increment}
    end

    test "a request that names its address many times, in any case, looks the environment up once" do
      # Each one differs, in the case of its host, as the same address written again would not.
      resources =
        for n <- 1..13 do
          {upper, lower} = String.split_at("mcp.ehos.test", n)
          "https://" <> String.upcase(upper) <> lower <> "/" <> @environment
        end

      query = request(%{}) <> Enum.map_join(resources, &("&resource=" <> URI.encode_www_form(&1)))

      lookups =
        count_environment_lookups(fn ->
          build_conn() |> get("/oauth/authorize?" <> query) |> redirected_to(302)
        end)

      assert lookups == 1
    end

    test "an answer counts only for the environment its page named, not one created again under its name",
         %{grace: grace, environment: environment} do
      shown = grace |> signed_in_for_inspector() |> authorize()
      assert html_response(shown, 200) =~ "sign-in-consent"

      Repo.update_all(from(e in Environment, where: e.id == ^environment.id),
        set: [removed_at: DateTime.utc_now(:second)]
      )

      _again = environment_fixture(%{name: @environment})

      # Asked again, for the environment now at the address, and that answer counts.
      asked_again = answer(shown, "read")
      assert html_response(asked_again, 200) =~ "sign-in-consent"

      url = asked_again |> answer("read") |> redirected_to(302)
      assert %{"code" => _code} = query(url)
    end

    test "a refresh is refused once the environment is removed, and after one of its name is created again",
         %{grace: grace, environment: environment} do
      %{"refresh_token" => refresh_token} = signed_in(grace, "read")

      Repo.update_all(from(e in Environment, where: e.id == ^environment.id),
        set: [removed_at: DateTime.utc_now(:second)]
      )

      assert %{"error" => "invalid_grant"} = refresh(refresh_token) |> json_response(400)

      _again = environment_fixture(%{name: @environment})
      assert %{"error" => "invalid_grant"} = refresh(refresh_token) |> json_response(400)
    end
  end

  describe "the client" do
    test "turned off, it is an unknown client at every endpoint", %{grace: grace} do
      mock_inspector(false)

      conn = grace |> signed_in_for_inspector() |> authorize()
      assert html_response(conn, 400) =~ "EHOS does not know the application"

      assert %{"error" => "invalid_client"} =
               token(%{
                 "grant_type" => "refresh_token",
                 "client_id" => "mcp-inspector",
                 "refresh_token" => "r"
               })
               |> json_response(401)
    end

    test "turning it off ends its sign-ins", %{grace: grace} do
      %{"refresh_token" => refresh_token} = signed_in(grace, "read")
      assert row(refresh_token)

      mock_inspector(false)
      :ok = SignIn.end_turned_off_clients(DateTime.add(DateTime.utc_now(), 1))

      refute row(refresh_token)
      mock_inspector(true)

      assert %{"error" => "invalid_grant"} = refresh(refresh_token) |> json_response(400)
    end

    test "turning it off leaves its codes to expire, unexchanged, rather than scan for them",
         %{grace: grace} do
      code = code(grace, "read")

      mock_inspector(false)
      :ok = SignIn.end_turned_off_clients(DateTime.add(DateTime.utc_now(), 1))

      assert Repo.get(Ehos.SignInSessions.Code, Secret.hash(code))
      assert %{"error" => "invalid_client"} = code |> exchange() |> json_response(401)
    end

    test "turned on, its sign-ins are kept", %{grace: grace} do
      %{"refresh_token" => refresh_token} = signed_in(grace, "read")
      :ok = SignIn.end_turned_off_clients(DateTime.add(DateTime.utc_now(), 1))

      assert row(refresh_token)
    end

    test "a node started with it off keeps a sign-in begun after it started, as a newer node with it on makes during the rollout that turns it on",
         %{grace: grace} do
      started_at = DateTime.add(DateTime.utc_now(), -60)
      %{"refresh_token" => refresh_token} = signed_in(grace, "read")

      mock_inspector(false)
      :ok = SignIn.end_turned_off_clients(started_at)

      assert row(refresh_token)
    end

    test "a node started with it off ends a sign-in begun after it started once it is an hour old, so turning it on again does not bring it back",
         %{grace: grace} do
      started_at = DateTime.add(DateTime.utc_now(), -3 * 3_600)
      %{"refresh_token" => refresh_token} = signed_in(grace, "read")
      %RefreshToken{family_id: family} = row(refresh_token)

      Repo.update_all(from(t in RefreshToken, where: t.family_id == ^family),
        set: [issued_at: DateTime.add(DateTime.utc_now(:second), -2 * 3_600)]
      )

      mock_inspector(false)
      :ok = SignIn.end_turned_off_clients(started_at)

      refute row(refresh_token)
    end

    test "a client_id that is neither built in nor listed is refused" do
      for client_id <- ["https://claude.ai/oauth/mcp-oauth-client-metadata", "mcp-inspector2"] do
        conn = build_conn() |> get("/oauth/authorize?" <> request(%{"client_id" => client_id}))
        assert html_response(conn, 400) =~ "EHOS does not know the application", client_id

        assert %{"error" => "invalid_client"} =
                 token(%{
                   "grant_type" => "authorization_code",
                   "client_id" => client_id,
                   "code" => "c"
                 })
                 |> json_response(401)
      end
    end

    test "it may not use the client credentials grant, nor the person exchange",
         %{grace: grace} do
      assert %{"error" => "unauthorized_client"} =
               token(%{"grant_type" => "client_credentials", "client_id" => "mcp-inspector"})
               |> json_response(400)

      %{"access_token" => assistant_token} = signed_in(grace, "write")

      assert token(%{
               "grant_type" => "urn:ietf:params:oauth:grant-type:token-exchange",
               "client_id" => "mcp-inspector",
               "subject_token" => assistant_token,
               "subject_token_type" => PersonExchange.subject_token_type()
             })
             |> json_response(400) == %{
               "error" => "unauthorized_client",
               "error_description" => "this client is no application's"
             }
    end

    test "it revokes its own sign-in", %{grace: grace} do
      %{"refresh_token" => refresh_token} = signed_in(grace, "read")

      conn = revoke(%{"client_id" => "mcp-inspector", "token" => refresh_token})
      assert json_response(conn, 200) == %{}

      assert %{"error" => "invalid_grant"} = refresh(refresh_token) |> json_response(400)
    end

    test "its sign-in ends a day after the person signed in", %{grace: grace} do
      %{"refresh_token" => refresh_token} = signed_in(grace, "read")
      age(refresh_token, 24 * 60 * 60)

      assert refresh(refresh_token) |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "sign in expired"
             }
    end

    test "a password changed ends its sign-in, and its codes not yet exchanged", %{grace: grace} do
      %{"refresh_token" => refresh_token} = signed_in(grace, "read")
      code = code(grace, "read")

      {:ok, _} =
        Ehos.Accounts.update_person_password(Scope.for_person(grace), %{
          password: "a new password!"
        })

      assert %{"error" => "invalid_grant"} = refresh(refresh_token) |> json_response(400)
      assert %{"error" => "invalid_grant"} = code |> exchange() |> json_response(400)
    end

    test "a password typed before a people manager signed the person's terminals out gives no code at the consent",
         %{grace: grace} do
      consent =
        grace
        |> signed_in_for_inspector()
        |> put_session(:signed_in_for, %{
          "client_id" => "mcp-inspector",
          "request" => digest(request()),
          "at" => System.os_time(:second) - 60
        })
        |> authorize()

      assert get_session(consent, :consent_for)
      :ok = SignIn.sign_out_terminals(grace.id)

      assert consent |> answer("read") |> redirected_to() == ~p"/people/log-in"
      assert Repo.aggregate(Ehos.SignInSessions.Code, :count) == 0
    end

    test "a code from before the person's terminals were signed out is not exchanged",
         %{grace: grace} do
      code = code(grace, "read")

      grace
      |> Ecto.Changeset.change(terminals_signed_out_at: DateTime.utc_now())
      |> Repo.update!()

      body = code |> exchange() |> json_response(400)

      assert body["error_description"] ==
               "the person's sign-ins from their computer were ended; sign in again"
    end

    test "a person who may no longer open the console is renewed for nothing", %{grace: grace} do
      %{"refresh_token" => refresh_token} = signed_in(grace, "read")

      Repo.delete_all(
        from b in Ehos.Authority.RoleBinding,
          where: b.principal_id == ^grace.id and b.role == "ehos.member"
      )

      assert %{"error" => "invalid_grant"} = refresh(refresh_token) |> json_response(400)
      assert [_] = refusals("credential.issue", "missing_capability")
    end
  end

  describe "ending a sign-in" do
    test "the person ends it through EHOS's API; its refresh, its next exchange and its view are refused",
         %{grace: grace, own_address: own_address} do
      body = signed_in(grace, "read")
      token = body["access_token"]
      sign_in = row(body["refresh_token"]).family_id

      # Before: the view answers, and the exchange is refused only because the application opens
      # nothing to assistants.
      assert {:ok, %{"environment" => @environment}} = view_for(token)
      assert exchange_for(token, own_address) == {:error, :invalid_grant}
      assert exchange_reasons(grace) == ["no_capability"]

      assert [%{"id" => ^sign_in, "client_id" => "mcp-inspector"}] =
               grace
               |> me(:get, "/api/v1/me/assistant-sign-ins")
               |> json_response(200)
               |> Map.fetch!("assistant_sign_ins")

      assert grace
             |> me(:delete, "/api/v1/me/assistant-sign-ins/#{sign_in}")
             |> json_response(200) == %{"ended" => 1}

      assert %{"error" => "invalid_grant"} =
               body["refresh_token"] |> refresh() |> json_response(400)

      assert exchange_for(token, own_address) == {:error, :invalid_grant}
      assert exchange_reasons(grace) == ["no_capability", "sign_in_ended"]
      assert view_for(token) == {:error, "invalid_grant"}
    end
  end

  describe "cross-origin requests" do
    test "are answered from a loopback origin at the token, metadata and revocation endpoints" do
      for path <- ["/oauth/token", "/oauth/revoke", "/.well-known/openid-configuration"] do
        conn =
          build_conn()
          |> put_req_header("origin", "http://127.0.0.1:6274")
          |> put_req_header("access-control-request-method", "POST")
          |> options(path)

        assert conn.status == 204, path
        assert get_resp_header(conn, "access-control-allow-origin") == ["http://127.0.0.1:6274"]
        assert get_resp_header(conn, "access-control-allow-credentials") == []
      end

      conn =
        build_conn()
        |> put_req_header("origin", "http://[::1]:6274")
        |> get("/.well-known/openid-configuration")

      assert get_resp_header(conn, "access-control-allow-origin") == ["http://[::1]:6274"]
      # D-262: a page reads how long a 429 asks it to wait.
      assert get_resp_header(conn, "access-control-expose-headers") == ["Retry-After"]
    end

    test "an OPTIONS that is no preflight request is answered with nothing, by no endpoint" do
      for path <- ["/oauth/token", "/oauth/revoke", "/.well-known/openid-configuration"] do
        conn =
          build_conn()
          |> put_req_header("content-type", "application/x-www-form-urlencoded")
          |> options(path)

        assert conn.status == 204, path
        assert conn.resp_body == "", path
      end
    end

    test "are not answered at the authorization endpoint" do
      conn =
        build_conn()
        |> put_req_header("origin", "http://127.0.0.1:6274")
        |> get("/oauth/authorize?" <> request())

      assert get_resp_header(conn, "access-control-allow-origin") == []
    end

    test "are not answered from any other origin" do
      for origin <- ["http://localhost:6274", "https://127.0.0.1:6274", "https://evil.example"] do
        conn =
          build_conn()
          |> put_req_header("origin", origin)
          |> put_req_header("access-control-request-method", "POST")
          |> options("/oauth/token")

        assert get_resp_header(conn, "access-control-allow-origin") == [], origin
      end
    end
  end

  ## Helpers

  defp authorize(conn, extra \\ %{}), do: get(conn, "/oauth/authorize?" <> request(extra))

  defp request(extra \\ %{}) do
    challenge = Base.url_encode64(:crypto.hash(:sha256, @verifier), padding: false)

    %{
      "response_type" => "code",
      "client_id" => "mcp-inspector",
      "redirect_uri" => @redirect,
      "scope" => @both,
      "state" => "the-state",
      "code_challenge" => challenge,
      "code_challenge_method" => "S256",
      "resource" => @mcp
    }
    |> Map.merge(extra)
    |> URI.encode_query()
  end

  # A browser where `person` has just typed their password for the inspector's request with
  # `extra`, as EhosWeb.PersonAuth marks a log-in by password made for a sign-in in progress.
  defp signed_in_for_inspector(person, extra \\ %{}) do
    build_conn()
    |> log_in_person(person)
    |> put_session(:signed_in_for, %{
      "client_id" => "mcp-inspector",
      "request" => EhosWeb.PersonAuth.request_digest(request(extra)),
      "at" => System.os_time(:second),
      "at_us" => System.os_time(:microsecond)
    })
  end

  # The answer as the page posts it, naming the request it was shown for.
  defp post_answer(conn, answer) do
    %{"mark" => %{"request" => request}} = get_session(conn, :consent_for)

    conn
    |> recycle()
    |> post("/oauth/authorize/consent", %{"answer" => answer, "request" => request})
  end

  defp digest(query), do: EhosWeb.PersonAuth.request_digest(query)

  # The person's answer on the consent page `conn` shows, and the request made again with it, as
  # the continue page makes it.
  defp answer(conn, answer) do
    answered = post_answer(conn, answer)
    "/oauth/authorize/continue?" <> query = redirected_to(answered, 303)
    answered |> recycle() |> get("/oauth/authorize?" <> query)
  end

  defp code(person, answer) do
    %{"code" => code} =
      person
      |> signed_in_for_inspector()
      |> authorize()
      |> answer(answer)
      |> redirected_to(302)
      |> query()

    code
  end

  defp signed_in(person, answer), do: person |> code(answer) |> exchange() |> json_response(200)

  defp query(url), do: url |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()

  defp token(params) do
    build_conn()
    |> put_req_header("content-type", "application/x-www-form-urlencoded")
    |> post("/oauth/token", URI.encode_query(params))
  end

  defp revoke(params) do
    build_conn()
    |> put_req_header("content-type", "application/x-www-form-urlencoded")
    |> post("/oauth/revoke", URI.encode_query(params))
  end

  defp exchange(code, extra \\ %{}) do
    token(
      Map.merge(
        %{
          "grant_type" => "authorization_code",
          "client_id" => "mcp-inspector",
          "code" => code,
          "redirect_uri" => @redirect,
          "code_verifier" => @verifier
        },
        extra
      )
    )
  end

  defp refresh(refresh_token, extra \\ %{}) do
    token(
      Map.merge(
        %{
          "grant_type" => "refresh_token",
          "client_id" => "mcp-inspector",
          "refresh_token" => refresh_token
        },
        extra
      )
    )
  end

  defp exchange_for(token, resource),
    do: AssistantExchange.exchange(%{"subject_token" => token, "resource" => resource})

  # The view as the MCP server asks EHOS's internal listener for it, with its own service
  # account's token: the JSON EHOS sends, decoded, or the refusal it names.
  defp view_for(token) do
    tokens = :"tokens_#{System.unique_integer([:positive])}"
    start_supervised!({ServiceAccountTokens, name: tokens}, id: tokens)

    expect(ClusterMock, :review_token, fn _token, "ehos-governance-internal" ->
      {:ok, "system:serviceaccount:ehos-system:ehos-mcp"}
    end)

    opts =
      Internal.Router.init(
        audience: "ehos-governance-internal",
        account: "system:serviceaccount:ehos-system:ehos-gateway",
        mcp_account: "system:serviceaccount:ehos-system:ehos-mcp",
        tokens: tokens
      )

    payload =
      Base.url_encode64(JSON.encode!(%{exp: System.os_time(:second) + 3_600}), padding: false)

    conn =
      :post
      |> Plug.Test.conn("/internal/v1/assistants/view", JSON.encode!(%{subject_token: token}))
      |> put_req_header("content-type", "application/json")
      |> put_req_header("authorization", "Bearer e30." <> payload <> ".c2ln")
      |> Internal.Router.call(opts)

    case {conn.status, JSON.decode!(conn.resp_body)} do
      {200, view} ->
        assert get_resp_header(conn, "content-type") == ["application/json; charset=utf-8"]
        {:ok, view}

      {400, %{"error" => error}} ->
        {:error, error}

      {status, body} ->
        flunk("the internal listener answered #{status}: #{inspect(body)}")
    end
  end

  defp exchange_reasons(person) do
    Repo.all(
      from e in Event,
        where: e.action == "credential.assistant_exchange" and e.subject_id == ^person.id,
        select: e.reason
    )
    |> Enum.sort()
  end

  # A call of EHOS's API as `person`, with a credential for its audience.
  defp me(person, method, path) do
    {:ok, %{token: token}} = ehos_credential(person)

    build_conn()
    |> put_req_header("authorization", "Bearer #{token}")
    |> dispatch(@endpoint, method, path)
  end

  defp claims(token) do
    {:ok, claims} = Joken.peek_claims(token)
    claims
  end

  defp row(refresh_token), do: Repo.get(RefreshToken, Secret.hash(refresh_token))

  defp age(refresh_token, seconds) do
    %RefreshToken{data: data} = row = row(refresh_token)

    row
    |> Ecto.Changeset.change(data: Map.update!(data, "auth_time", &(&1 - seconds)))
    |> Repo.update!()
  end

  # How many statements this process makes on the environments table while `fun` runs; the
  # handler sees every process's queries, and the tests run at the same time.
  defp count_environment_lookups(fun) do
    test = self()
    handler = "environment-lookups-#{System.unique_integer([:positive])}"

    :ok =
      :telemetry.attach(
        handler,
        [:ehos, :repo, :query],
        fn _event, _measurements, %{query: sql}, _config ->
          if self() == test and sql =~ ~s(FROM "environments"),
            do: send(test, :environment_lookup)
        end,
        nil
      )

    try do
      fun.()
    after
      :telemetry.detach(handler)
    end

    count_messages(:environment_lookup, 0)
  end

  defp count_messages(message, count) do
    receive do
      ^message -> count_messages(message, count + 1)
    after
      0 -> count
    end
  end

  # As a sign-in made before D-215 keeps it: consented for the root, and naming no environment.
  defp before_environments(refresh_token) do
    %RefreshToken{data: data} = row = row(refresh_token)

    claims =
      data["claims"]
      |> Map.delete("environment")
      |> Map.put("granted", ["https://mcp.ehos.test/"])

    row |> Ecto.Changeset.change(data: Map.put(data, "claims", claims)) |> Repo.update!()
  end

  defp refusals(action, reason) do
    Repo.all(
      from e in Event,
        where: e.action == ^action and e.outcome == :refused and e.reason == ^reason
    )
  end

  defp mock_fetch(clients), do: stub(ClientsMock, :fetch, &Map.fetch(clients, &1))
  defp mock_inspector(on?), do: stub(SettingsMock, :mcp_inspector?, fn -> on? end)
end
