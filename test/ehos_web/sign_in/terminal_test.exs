defmodule EhosWeb.SignIn.TerminalTest do
  # D-89: the terminal, `ehosctl`, as a public client of the provider. Its client is built in, so
  # Ehos.SignIn.ClientsMock knows no client, and a test that names a workload's says so.
  use EhosWeb.ConnCase, async: true, group: :office_application

  import EhosWeb.PlainPage
  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Hammox

  alias Attesto.Secret
  alias Ehos.Accounts
  alias Ehos.Accounts.{Factors, Scope}
  alias Ehos.Applications.Application
  alias Ehos.Audit.Event
  alias Ehos.Credentials
  alias Ehos.Deployments
  alias Ehos.Repo
  alias Ehos.SignIn
  alias Ehos.SignIn.ClientsMock
  alias Ehos.SignInSessions.{Code, RefreshToken}
  alias EhosWeb.Plugs.TokenBody

  @moduletag evidence: "D-89"

  @verifier String.duplicate("t", 43)
  @redirect "http://127.0.0.1:53682/callback"

  setup do
    mock_fetch(%{})

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    production = environment_fixture(%{name: "production-#{System.unique_integer([:positive])}"})
    own_version = submit_manifest!(administrator)
    other_name = "ledger#{System.unique_integer([:positive])}"

    other_version =
      submit_manifest!(administrator, rename_manifest(manifest_fixture(), other_name))

    {:ok, _} = put_in_force(admin, own_version, production)
    {:ok, _} = put_in_force(admin, other_version, production)
    own_name = Repo.get!(Application, own_version.application_id).name

    grace = person_fixture()

    bind_role(
      grace,
      "office.accountant",
      {:application, own_version.application_id, production.id}
    )

    %{
      grace: grace,
      own: "#{own_name}/#{production.name}",
      own_address: Deployments.web_address(own_name, production.name),
      other_address: Deployments.web_address(other_name, production.name),
      other_target: {:application, other_version.application_id, production.id}
    }
  end

  ## Helpers

  defp authorize(conn, extra \\ %{}), do: get(conn, "/oauth/authorize?" <> request(extra))

  defp request(extra \\ %{}) do
    challenge = Base.url_encode64(:crypto.hash(:sha256, @verifier), padding: false)

    %{
      "response_type" => "code",
      "client_id" => "ehosctl",
      "redirect_uri" => @redirect,
      "scope" => "openid",
      "state" => "the-state",
      "nonce" => "the-nonce",
      "code_challenge" => challenge,
      "code_challenge_method" => "S256"
    }
    |> Map.merge(extra)
    |> URI.encode_query()
  end

  # A browser where `person` has just typed their password for the terminal's request with
  # `extra`, as EhosWeb.PersonAuth marks a log-in by password made for a sign-in in progress.
  defp signed_in_for_terminal(person, extra \\ %{}),
    do: build_conn() |> log_in_person(person) |> mark(request(extra))

  defp mark(conn, query, overrides \\ %{}) do
    put_session(
      conn,
      :signed_in_for,
      Map.merge(
        %{
          "client_id" => "ehosctl",
          "request" => EhosWeb.PersonAuth.request_digest(query),
          "at" => System.os_time(:second),
          "at_us" => System.os_time(:microsecond)
        },
        overrides
      )
    )
  end

  # A code for `person`, who has just entered their password for it.
  defp code(person) do
    %{"code" => code} =
      person |> signed_in_for_terminal() |> authorize() |> redirected_to(302) |> query()

    code
  end

  # #410: a browser where `ehosctl login`'s request (`max_age=0`) sent the person to log in, a
  # sign-in link signed them in, and the request, made again, sent them back to the log-in page.
  defp sent_back_after_link(person) do
    sent = authorize(build_conn(), %{"max_age" => "0"})
    assert redirected_to(sent) == ~p"/people/log-in"

    {token, _hashed} = generate_person_magic_link_token(person)
    logged_in = sent |> recycle() |> post(~p"/people/log-in", %{"person" => %{"token" => token}})

    "/oauth/authorize/continue?" <> query = redirected_to(logged_in)
    returned = logged_in |> recycle() |> get("/oauth/authorize?" <> query)
    assert redirected_to(returned) == ~p"/people/log-in"

    recycle(returned)
  end

  # A browser where the client `client_id`'s sign-in is in progress, as the authorization endpoint
  # leaves it.
  defp pending_for(conn, client_id) do
    conn
    |> put_session(
      :person_return_to,
      "/oauth/authorize/continue?" <> URI.encode_query(%{"client_id" => client_id})
    )
    |> put_session(:sign_in, %{
      "client_id" => client_id,
      "why" => "required",
      "at" => System.os_time(:second),
      "at_us" => System.os_time(:microsecond)
    })
  end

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
          "client_id" => "ehosctl",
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
          "client_id" => "ehosctl",
          "refresh_token" => refresh_token
        },
        extra
      )
    )
  end

  defp signed_in(person), do: person |> code() |> exchange() |> json_response(200)

  defp claims(token) do
    {:ok, claims} = Joken.peek_claims(token)
    claims
  end

  defp row(refresh_token), do: Repo.get(RefreshToken, Secret.hash(refresh_token))

  defp refusals(action, reason) do
    Repo.all(
      from e in Event,
        where: e.action == ^action and e.outcome == :refused and e.reason == ^reason
    )
  end

  ## Signing in

  describe "signing in" do
    test "a person signs in through a loopback address with PKCE, and gets a credential for EHOS's API",
         %{grace: grace} do
      body = signed_in(grace)

      credential = claims(body["access_token"])
      assert credential["aud"] == "ehos"
      assert credential["sub"] == grace.id
      assert credential["client_id"] == "ehosctl"
      assert credential["cap"] == []
      assert {:ok, _claims} = Credentials.verify(body["access_token"], "ehos")

      assert claims(body["id_token"])["aud"] == "ehosctl"
      assert is_binary(body["refresh_token"])
    end

    test "any port and the IPv6 loopback address are accepted", %{grace: grace} do
      for redirect <- ["http://127.0.0.1:1/callback", "http://[::1]:65535/callback"] do
        url =
          grace
          |> signed_in_for_terminal(%{"redirect_uri" => redirect})
          |> authorize(%{"redirect_uri" => redirect})
          |> redirected_to(302)

        assert String.starts_with?(url, redirect <> "?")
        assert %{"code" => _code} = query(url)
      end
    end

    test "a redirect that is not the loopback's callback is refused without redirecting",
         %{grace: grace} do
      for redirect <- [
            "http://localhost:53682/callback",
            "https://127.0.0.1:53682/callback",
            "http://127.0.0.1:53682/other",
            "http://127.0.0.1/callback",
            "http://127.0.0.1:99999/callback",
            "http://example.com:53682/callback"
          ] do
        conn =
          grace
          |> signed_in_for_terminal(%{"redirect_uri" => redirect})
          |> authorize(%{"redirect_uri" => redirect})

        assert html_response(conn, 400) =~ "does not return to its application", redirect
      end
    end

    test "a person signed in to the console enters their password again for the terminal",
         %{grace: grace} do
      conn = build_conn() |> log_in_person(grace) |> authorize()

      assert redirected_to(conn) == ~p"/people/log-in"
      assert %{"why" => "required", "client_id" => "ehosctl"} = get_session(conn, :sign_in)
    end

    test "a log-in made for the terminal more than five minutes ago counts no more",
         %{grace: grace} do
      conn =
        build_conn()
        |> log_in_person(grace)
        |> mark(request(), %{"at" => System.os_time(:second) - 301})
        |> authorize()

      assert redirected_to(conn) == ~p"/people/log-in"
    end

    test "a log-in made for a workload's pages does not count for the terminal",
         %{grace: grace} do
      conn =
        build_conn()
        |> log_in_person(grace)
        |> mark(request(), %{"client_id" => "ledger/production"})
        |> authorize()

      assert redirected_to(conn) == ~p"/people/log-in"
    end

    test "a workload's pages signing in meanwhile leave the terminal's mark be", %{grace: grace} do
      conn =
        build_conn()
        |> log_in_person(grace)
        |> mark(request())
        |> get("/oauth/authorize?client_id=ledger%2Fproduction&response_type=code")

      assert get_session(conn, :signed_in_for)

      assert %{"code" => _code} =
               conn |> recycle() |> authorize() |> redirected_to(302) |> query()
    end

    test "a log-in made for one request does not count for another", %{grace: grace} do
      conn =
        build_conn()
        |> log_in_person(grace)
        |> mark(request())
        |> authorize(%{"redirect_uri" => "http://127.0.0.1:40000/callback"})

      assert redirected_to(conn) == ~p"/people/log-in"
    end

    test "a mailed link does not count for the terminal: it names no client" do
      person = person_fixture()
      sent = build_conn() |> log_in_person(person) |> authorize()
      {token, _hashed} = generate_person_magic_link_token(person)

      logged_in =
        sent |> recycle() |> post(~p"/people/log-in", %{"person" => %{"token" => token}})

      refute get_session(logged_in, :signed_in_for)
      assert logged_in |> recycle() |> authorize() |> redirected_to() == ~p"/people/log-in"
    end

    # #410: an interrupted `ehosctl login` left its request to return to; a sign-in link then
    # signed the person in, and the request sent them back to log in without a word.
    test "a sign-in link back to the terminal's request is told why it lands on the log-in page" do
      lv = person_fixture() |> sent_back_after_link() |> open_page(~p"/people/log-in")

      assert page_text(lv, "#terminal-needs-password") =~ "sign-in link"

      assert on_page?(
               lv,
               ~s(#cancel-terminal-sign-in[href="/people/log-in/sign-in"][data-method="delete"])
             )
    end

    # #410: left in the session, the terminal's request took every later log-in back to itself,
    # and from there to the log-in page, each time for another 30 minutes.
    test "cancelling the terminal's sign-in goes to the console, and later log-ins stay there" do
      person = set_password(person_fixture())
      cancelled = person |> sent_back_after_link() |> delete(~p"/people/log-in/sign-in")

      assert redirected_to(cancelled) == ~p"/"
      refute get_session(cancelled, :person_return_to)
      refute get_session(cancelled, :sign_in)

      lv = cancelled |> recycle() |> open_page(~p"/people/log-in")
      refute on_page?(lv, "#terminal-sign-in")

      logged_in =
        cancelled
        |> recycle()
        |> post(~p"/people/log-in", %{
          "person" => %{"email" => person.email, "password" => valid_person_password()}
        })

      refute redirected_to(logged_in) =~ "/oauth/authorize"
    end

    test "cancelling ends the terminal's mark, and works for someone signed out too" do
      signed_in = build_conn() |> log_in_person(person_fixture()) |> pending_for("ehosctl")
      signed_out = build_conn() |> init_test_session(%{}) |> pending_for("ehosctl")

      for conn <- [signed_in, signed_out] do
        cancelled = conn |> mark(request()) |> delete(~p"/people/log-in/sign-in")

        assert redirected_to(cancelled) == ~p"/"
        refute get_session(cancelled, :person_return_to)
        refute get_session(cancelled, :sign_in)
        refute get_session(cancelled, :signed_in_for)
      end
    end

    # An application's sign-in begun in another tab replaces the terminal's: cancelling the
    # terminal's from the first tab leaves it be.
    test "cancelling leaves an application's sign-in begun since in another tab", %{own: own} do
      conn = build_conn() |> log_in_person(person_fixture()) |> pending_for(own)
      cancelled = delete(conn, ~p"/people/log-in/sign-in")

      assert redirected_to(cancelled) == ~p"/"
      assert get_session(cancelled, :person_return_to) =~ "/oauth/authorize/continue?"
      assert %{"client_id" => ^own} = get_session(cancelled, :sign_in)
    end

    test "the log-in made for the terminal's request gives it a code, once" do
      person = person_fixture() |> set_password()

      sent = build_conn() |> log_in_person(person) |> authorize()
      assert redirected_to(sent) == ~p"/people/log-in"

      logged_in =
        sent
        |> recycle()
        |> post(~p"/people/log-in", %{
          "person" => %{"email" => person.email, "password" => valid_person_password()}
        })

      assert %{"client_id" => "ehosctl"} = get_session(logged_in, :signed_in_for)

      returned = logged_in |> recycle() |> authorize()
      assert %{"code" => code} = returned |> redirected_to(302) |> query()
      assert %{"access_token" => _} = code |> exchange() |> json_response(200)

      # The mark is spent: the next request asks for the password again.
      assert returned |> recycle() |> authorize() |> redirected_to() == ~p"/people/log-in"
    end

    test "a password typed for the terminal before a people manager signed its terminals out gives no code",
         %{grace: grace} do
      conn =
        build_conn()
        |> log_in_person(grace)
        |> mark(request(), %{"at" => System.os_time(:second) - 60, "at_us" => nil})

      :ok = SignIn.sign_out_terminals(grace.id)

      assert conn |> authorize() |> redirected_to() == ~p"/people/log-in"
      assert Repo.aggregate(Ehos.SignInSessions.Code, :count) == 0
    end

    test "a password typed in the same second as, but before, a people manager signed the terminals out gives no code; one typed after it does",
         %{grace: grace} do
      :ok = SignIn.sign_out_terminals(grace.id)
      signed_out = Repo.reload!(grace).terminals_signed_out_at
      signed_out_us = DateTime.to_unix(signed_out, :microsecond)

      typed_at = fn at_us ->
        build_conn()
        |> log_in_person(grace)
        |> mark(request(), %{"at" => DateTime.to_unix(signed_out), "at_us" => at_us})
        |> authorize()
        |> redirected_to()
      end

      assert typed_at.(signed_out_us - 1) == ~p"/people/log-in"
      assert typed_at.(signed_out_us + 1) =~ "code="
    end

    test "a mark with no microseconds, from a node before them, counts as made at the start of its second",
         %{grace: grace} do
      :ok = SignIn.sign_out_terminals(grace.id)
      second = DateTime.to_unix(Repo.reload!(grace).terminals_signed_out_at)

      typed_at = fn at ->
        build_conn()
        |> log_in_person(grace)
        |> mark(request(), %{"at" => at, "at_us" => nil})
        |> authorize()
        |> redirected_to()
      end

      assert typed_at.(second) == ~p"/people/log-in"
      assert typed_at.(second + 1) =~ "code="
    end

    test "no code is issued once the browser session asking is gone", %{grace: grace} do
      # As when a password change ends the session while the request is decided (#324's review):
      # the decision takes the terminals lock and finds the session it names no longer there.
      params = URI.decode_query(request())

      mark = %{
        "client_id" => "ehosctl",
        "at" => System.os_time(:second),
        "at_us" => System.os_time(:microsecond)
      }

      assert SignIn.authorize(params, Scope.for_person(grace), "a-session-gone", mark) ==
               {:sign_in, :required}

      assert Repo.aggregate(Ehos.SignInSessions.Code, :count) == 0
    end

    test "prompt=none is refused, so no page gets a code silently", %{grace: grace} do
      url =
        grace
        |> signed_in_for_terminal(%{"prompt" => "none"})
        |> authorize(%{"prompt" => "none"})
        |> redirected_to(302)

      assert query(url) == %{
               "error" => "login_required",
               "error_description" => "the terminal signs in with a password",
               "iss" => "https://ehos.test",
               "state" => "the-state"
             }
    end

    @tag evidence: "D-131"
    test "someone who may not open the console is refused, and recorded" do
      person = person_fixture()

      refused =
        build_conn() |> log_in_person(person, member: false) |> mark(request()) |> authorize()

      # The terminal is told at its own address, so `ehosctl login` ends rather than waits.
      assert refused |> redirected_to(302) |> query() == %{
               "error" => "access_denied",
               "error_description" => "this account may not use EHOS's console or terminal",
               "iss" => "https://ehos.test",
               "state" => "the-state"
             }

      assert [refusal] = refusals("sign_in.authorize", "missing_capability")
      assert refusal.capability == "ehos.console.use"
    end

    @tag evidence: "D-131"
    test "a terminal whose person lost ehos.member is renewed for nothing, and that is recorded",
         %{grace: grace, own_address: address} do
      signed = signed_in(grace)

      Repo.delete_all(
        from b in Ehos.Authority.RoleBinding,
          where: b.principal_id == ^grace.id and b.role == "ehos.member"
      )

      # Refused under the bindings' lock, as a refusal of what was named: the sign-in itself for
      # EHOS's API, the target for an application.
      assert signed["refresh_token"] |> refresh() |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "this account may not use EHOS's console or terminal"
             }

      assert signed["refresh_token"]
             |> refresh(%{"resource" => address})
             |> json_response(400) == %{
               "error" => "invalid_target",
               "error_description" => "no role there"
             }

      assert [_, _] = refusals("credential.issue", "missing_capability")
    end

    test "a person holding only ehos.member signs in, to EHOS's API" do
      nobody = person_fixture()
      assert %{"access_token" => token} = signed_in(nobody)
      assert claims(token)["aud"] == "ehos"
    end

    test "the terminal names no resource when it signs in", %{grace: grace, own_address: address} do
      url =
        grace
        |> signed_in_for_terminal(%{"resource" => address})
        |> authorize(%{"resource" => address})
        |> redirected_to(302)

      assert query(url) == %{
               "error" => "invalid_target",
               "error_description" => "a resource this client may not get credentials for",
               "iss" => "https://ehos.test",
               "state" => "the-state"
             }
    end

    test "the code exchange without the PKCE verifier is refused", %{grace: grace} do
      conn = grace |> code() |> exchange(%{"code_verifier" => ""})

      assert json_response(conn, 400) == %{
               "error" => "invalid_grant",
               "error_description" => "pkce failed"
             }
    end
  end

  ## The client

  # D-257 (#2952): a code made for a session without a second factor before the requirement's day
  # gives no credential once the day has come.
  test "a code from a sign-in without a second factor is refused once a second factor is required",
       %{grace: grace} do
    code = code(grace)
    administrator = person_fixture()
    :ok = Accounts.put_second_factor_requirement!(Date.utc_today(), administrator)

    assert exchange(code) |> json_response(400) == %{
             "error" => "invalid_grant",
             "error_description" =>
               "a second factor is required; add one in the console, then sign in again"
           }
  end

  describe "the client" do
    test "the terminal may not prove itself with an assertion or a secret", %{grace: grace} do
      for extra <- [
            %{"client_secret" => "anything"},
            %{
              "client_assertion_type" => "urn:ietf:params:oauth:client-assertion-type:jwt-bearer",
              "client_assertion" => "a.b.c"
            }
          ] do
        conn = grace |> code() |> exchange(extra)
        assert %{"error" => "invalid_client"} = json_response(conn, 401)
      end
    end

    test "the terminal may not use the client credentials grant" do
      conn = token(%{"grant_type" => "client_credentials", "client_id" => "ehosctl"})

      assert json_response(conn, 400) == %{
               "error" => "unauthorized_client",
               "error_description" => "this client may not use client_credentials"
             }
    end

    test "no other client is public: a workload's is refused without its assertion" do
      # Refused before EHOS looks the client up: a request without an assertion is the terminal's.
      mock_no_fetch()

      for params <- [
            %{"grant_type" => "authorization_code", "code" => "c", "code_verifier" => @verifier},
            %{"grant_type" => "refresh_token", "refresh_token" => "r"},
            %{"grant_type" => "client_credentials"}
          ] do
        conn = token(Map.put(params, "client_id", "ledger/production"))
        assert %{"error" => "invalid_client"} = json_response(conn, 401), inspect(params)
      end

      conn = revoke(%{"client_id" => "ledger/production", "token" => "r"})

      assert json_response(conn, 401) == %{
               "error" => "invalid_client",
               "error_description" => "private_key_jwt is required"
             }
    end

    test "discovery says the terminal is public and may revoke" do
      document = build_conn() |> get("/.well-known/openid-configuration") |> json_response(200)

      assert document["token_endpoint_auth_methods_supported"] == ["private_key_jwt", "none"]
      assert document["revocation_endpoint"] == Credentials.issuer() <> "/oauth/revoke"
      assert document["revocation_endpoint_auth_methods_supported"] == ["none"]
    end
  end

  ## Credentials by renewal

  describe "a renewal" do
    test "names an application where a role is bound, and gets its credential",
         %{grace: grace, own: own, own_address: address} do
      %{"refresh_token" => refresh_token} = signed_in(grace)

      body = refresh(refresh_token, %{"resource" => address}) |> json_response(200)

      credential = claims(body["access_token"])
      assert credential["aud"] == own
      assert credential["client_id"] == "ehosctl"
      assert credential["cap"] != []
      assert is_binary(body["refresh_token"]) and body["refresh_token"] != refresh_token
    end

    test "naming nothing, or EHOS's issuer, gets EHOS's API", %{grace: grace} do
      %{"refresh_token" => first} = signed_in(grace)
      body = refresh(first) |> json_response(200)
      assert claims(body["access_token"])["aud"] == "ehos"

      body = refresh(body["refresh_token"], %{"resource" => Credentials.issuer()})
      assert claims(json_response(body, 200)["access_token"])["aud"] == "ehos"
    end

    test "an application where no role is bound is refused, recorded, and the token kept",
         %{grace: grace, other_address: address} do
      %{"refresh_token" => refresh_token} = signed_in(grace)

      conn = refresh(refresh_token, %{"resource" => address})

      assert json_response(conn, 400) == %{
               "error" => "invalid_target",
               "error_description" => "not in the sign-in's granted set"
             }

      assert [_refusal] = refusals("credential.issue", "no_capability")

      assert %{"access_token" => _} = refresh(refresh_token) |> json_response(200)
    end

    # P-4 (#376): the same forbidden credential, asked through the console and through a terminal,
    # leaves the same record.
    @tag evidence: "P-4"
    test "an application where no role is bound is recorded as the console records it",
         %{grace: grace, other_address: address, other_target: target} do
      _ = Ehos.Authority.bind_member(grace)
      assert Credentials.issue(Scope.for_person(grace), target) == {:error, :no_capability}
      [console] = refusals("credential.issue", "no_capability")

      %{"refresh_token" => refresh_token} = signed_in(grace)

      assert refresh(refresh_token, %{"resource" => address}) |> json_response(400) == %{
               "error" => "invalid_target",
               "error_description" => "not in the sign-in's granted set"
             }

      [terminal] = refusals("credential.issue", "no_capability") -- [console]

      # `via` is the surface itself, `console` or `api`, and differs by design.
      kept = [
        :actor_id,
        :action,
        :capability,
        :outcome,
        :reason,
        :application_id,
        :environment_id,
        :subject_id
      ]

      assert Map.take(terminal, kept) == Map.take(console, kept)
      assert terminal.details["roles"] == console.details["roles"]
      assert terminal.details["audience"] == console.details["audience"]
    end

    test "an address that is no application's is refused as invalid_target, recorded",
         %{grace: grace} do
      %{"refresh_token" => refresh_token} = signed_in(grace)

      conn = refresh(refresh_token, %{"resource" => "https://nowhere.example.org"})

      assert json_response(conn, 400) == %{
               "error" => "invalid_target",
               "error_description" => "not in the sign-in's granted set"
             }

      assert [_refusal] = refusals("credential.issue", "invalid_target")
    end

    test "a role binding removed stops the next credential for it",
         %{grace: grace, own_address: address} do
      %{"refresh_token" => refresh_token} = signed_in(grace)

      Repo.delete_all(from b in Ehos.Authority.RoleBinding, where: b.principal_id == ^grace.id)

      conn = refresh(refresh_token, %{"resource" => address})

      assert json_response(conn, 400) == %{
               "error" => "invalid_target",
               "error_description" => "not in the sign-in's granted set"
             }
    end

    test "a person disabled is refused as such, whatever they name, and recorded so",
         %{grace: grace, own_address: address} do
      %{"refresh_token" => refresh_token} = signed_in(grace)
      grace |> Ecto.Changeset.change(disabled_at: DateTime.utc_now(:second)) |> Repo.update!()

      conn = refresh(refresh_token, %{"resource" => address})

      assert json_response(conn, 400) == %{
               "error" => "invalid_grant",
               "error_description" => "the person may not sign in"
             }

      assert [_refusal] = refusals("credential.issue", "forbidden")
    end

    test "userinfo answers the terminal's credential for EHOS's API", %{grace: grace} do
      %{"access_token" => credential} = signed_in(grace)

      body =
        build_conn()
        |> put_req_header("authorization", "Bearer " <> credential)
        |> get("/oauth/userinfo")
        |> json_response(200)

      assert body["sub"] == grace.id
    end

    # D-262: the address is past its limit of refused credentials, and a good one is no refusal.
    test "a good token is answered while its address is past the limit of refused ones",
         %{grace: grace} do
      %{"access_token" => credential, "refresh_token" => first} = signed_in(grace)
      stub(EhosWeb.SettingsMock, :client_addresses?, fn -> true end)

      stub(Ehos.RateLimitMock, :hit, fn
        "anonymous:refused_credentials:" <> _address, _window, _limit, _increment ->
          {:deny, 9_000}

        key, window, limit, increment ->
          Ehos.RateLimitImpl.hit(key, window, limit, increment)
      end)

      assert "not-a-token" |> refresh() |> json_response(429)
      assert %{"refresh_token" => second} = first |> refresh() |> json_response(200)

      assert build_conn()
             |> put_req_header("authorization", "Bearer " <> credential)
             |> get("/oauth/userinfo")
             |> json_response(200)

      assert %{"client_id" => "ehosctl", "token" => second} |> revoke() |> json_response(200)
    end

    test "a refresh token used twice ends the sign-in", %{grace: grace} do
      %{"refresh_token" => first} = signed_in(grace)
      %{"refresh_token" => second} = refresh(first) |> json_response(200)

      assert refresh(first) |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "reuse detected"
             }

      assert refresh(second) |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "unknown refresh token"
             }
    end
  end

  ## Limits

  describe "the terminal's limits" do
    test "a refresh token lives three days unused", %{grace: grace} do
      # A minute ahead, so a read of the system clock would not match.
      now = DateTime.add(DateTime.utc_now(), 60)
      mock_now(now)
      %{"refresh_token" => refresh_token} = signed_in(grace)

      assert row(refresh_token).expires_at == DateTime.to_unix(now) + 3 * 24 * 60 * 60
    end

    test "a sign-in two days old still renews, past a page's twelve hours", %{grace: grace} do
      %{"refresh_token" => refresh_token} = signed_in(grace)
      age(refresh_token, 2 * 24 * 60 * 60)

      assert %{"access_token" => _} = refresh(refresh_token) |> json_response(200)
    end

    test "a sign-in renews until just before seven days", %{grace: grace} do
      %{"refresh_token" => refresh_token} = signed_in(grace)
      age(refresh_token, 7 * 24 * 60 * 60 - 60)

      assert %{"access_token" => _} = refresh(refresh_token) |> json_response(200)
    end

    test "a sign-in ends seven days after the person signed in", %{grace: grace} do
      %{"refresh_token" => refresh_token} = signed_in(grace)
      age(refresh_token, 7 * 24 * 60 * 60)

      assert refresh(refresh_token) |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "sign in expired"
             }
    end

    @tag evidence: "D-257"
    test "a code and its refresh tokens carry how the person signed in", %{grace: grace} do
      %{"code" => code} =
        build_conn()
        |> log_in_person(grace, first_factor: :mailbox)
        |> mark(request())
        |> authorize()
        |> redirected_to(302)
        |> query()

      factors = %{"first" => "mailbox", "second" => nil, "second_at" => nil}
      assert Repo.get(Code, Secret.hash(code)).data["claims"]["factors"] == factors

      %{"refresh_token" => first} = code |> exchange() |> json_response(200)
      assert row(first).data["claims"]["factors"] == factors

      %{"refresh_token" => renewed} = first |> refresh() |> json_response(200)
      assert row(renewed).data["claims"]["factors"] == factors
    end

    @tag evidence: "D-257"
    test "a refresh token from before EHOS recorded factors counts as one factor", %{grace: grace} do
      %{"refresh_token" => refresh_token} = signed_in(grace)
      old = row(refresh_token)

      old
      |> Ecto.Changeset.change(data: Map.update!(old.data, "claims", &Map.delete(&1, "factors")))
      |> Repo.update!()

      %{"refresh_token" => renewed} = refresh_token |> refresh() |> json_response(200)

      assert renewed
             |> row()
             |> Map.fetch!(:data)
             |> Map.fetch!("claims")
             |> Map.get("factors")
             |> Factors.from_claims() == Factors.before_recorded()
    end

    test "signing the browser out does not end the terminal's sign-in", %{grace: grace} do
      conn = signed_in_for_terminal(grace)
      {sid, _at} = Accounts.session_sign_in(get_session(conn, :person_token))

      %{"code" => code} = conn |> authorize() |> redirected_to(302) |> query()
      %{"refresh_token" => refresh_token} = code |> exchange() |> json_response(200)
      assert row(refresh_token).data["claims"]["sid"] == nil

      :ok = SignIn.sign_out(sid)

      assert %{"access_token" => _} = refresh(refresh_token) |> json_response(200)
    end

    test "a password changed cuts off the terminal's codes not yet exchanged", %{grace: grace} do
      code = code(grace)

      {:ok, _} =
        Accounts.update_person_password(Scope.for_person(grace), %{password: "a new password!"})

      assert code |> exchange() |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "invalid grant"
             }
    end

    test "a code from before the person's terminals were signed out is not exchanged",
         %{grace: grace} do
      code = code(grace)

      # The mark a signing-out sets, as one that ran while this code was being redeemed would have
      # (#324's review): the cut-off of codes that comes with it cannot reach a redeemed one.
      grace
      |> Ecto.Changeset.change(terminals_signed_out_at: DateTime.utc_now())
      |> Repo.update!()

      body = code |> exchange() |> json_response(400)
      assert body["error"] == "invalid_grant"
      assert body["error_description"] =~ "terminals were signed out"
    end

    test "a browser signing out while the code is exchanged leaves the terminal's sign-in be",
         %{grace: grace} do
      code = code(grace)
      Repo.delete_all(from t in Accounts.PersonToken, where: t.person_id == ^grace.id)

      assert %{"access_token" => _} = code |> exchange() |> json_response(200)
    end

    test "a password changed ends the terminal's sign-in", %{grace: grace} do
      %{"refresh_token" => refresh_token} = signed_in(grace)

      {:ok, _} =
        Accounts.update_person_password(Scope.for_person(grace), %{password: "a new password!"})

      assert refresh(refresh_token) |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "unknown refresh token"
             }
    end

    test "renewals of one sign-in are limited to sixty a minute",
         %{grace: grace, other_address: address} do
      %{"refresh_token" => refresh_token} = signed_in(grace)

      # Refused renewals keep the token, so one token is presented again and again.
      for _ <- 1..60 do
        assert refresh(refresh_token, %{"resource" => address}) |> json_response(400) == %{
                 "error" => "invalid_target",
                 "error_description" => "not in the sign-in's granted set"
               }
      end

      assert refresh(refresh_token) |> json_response(429) == %{
               "error" => "slow_down",
               "error_description" => "too many token requests"
             }
    end
  end

  # The sign-in began `seconds` ago: its refresh token's `auth_time` moved back.
  defp age(refresh_token, seconds) do
    %RefreshToken{data: data} = row = row(refresh_token)

    row
    |> Ecto.Changeset.change(data: Map.update!(data, "auth_time", &(&1 - seconds)))
    |> Repo.update!()
  end

  ## Signing out

  describe "revocation" do
    test "the terminal revokes its sign-in, recorded, and the token no longer renews",
         %{grace: grace} do
      %{"refresh_token" => refresh_token} = signed_in(grace)

      conn = revoke(%{"client_id" => "ehosctl", "token" => refresh_token})
      assert json_response(conn, 200) == %{}

      assert refresh(refresh_token) |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "unknown refresh token"
             }

      assert [%Event{outcome: :allowed, subject_id: subject}] =
               Repo.all(from e in Event, where: e.action == "sign_in.revoke")

      assert subject == grace.id
    end

    test "an unknown token, or a credential, is answered as served and changes nothing",
         %{grace: grace} do
      %{"access_token" => credential, "refresh_token" => refresh_token} = signed_in(grace)

      for token <- ["not-a-token", credential] do
        conn = revoke(%{"client_id" => "ehosctl", "token" => token})
        assert json_response(conn, 200) == %{}
      end

      assert Repo.all(from e in Event, where: e.action == "sign_in.revoke") == []
      assert %{"access_token" => _} = refresh(refresh_token) |> json_response(200)
    end

    test "only the terminal revokes, and a token is required" do
      conn = revoke(%{"client_id" => "ledger/production", "token" => "x"})

      assert json_response(conn, 401) == %{
               "error" => "invalid_client",
               "error_description" => "private_key_jwt is required"
             }

      conn = revoke(%{"client_id" => "ehosctl"})

      assert json_response(conn, 400) == %{
               "error" => "invalid_request",
               "error_description" => "token is required"
             }
    end

    # #168: refused before the router, as the token endpoint's is (RFC 7009 §2.2.1).
    test "a body too large is invalid_request in OAuth's JSON, uncached, whatever is accepted",
         %{grace: grace} do
      %{"refresh_token" => refresh_token} = signed_in(grace)
      padding = String.duplicate("p", TokenBody.max_bytes())

      for accept <- ["application/json", "text/html"] do
        conn =
          build_conn()
          |> put_req_header("accept", accept)
          |> put_req_header("content-type", "application/x-www-form-urlencoded")
          |> post(
            "/oauth/revoke",
            URI.encode_query(%{
              "client_id" => "ehosctl",
              "token" => refresh_token,
              "padding" => padding
            })
          )

        assert json_response(conn, 413) == %{
                 "error" => "invalid_request",
                 "error_description" => "the request body is too large"
               }

        assert get_resp_header(conn, "cache-control") == ["no-store"]
      end

      assert %{"access_token" => _} = refresh(refresh_token) |> json_response(200)
    end
  end

  # The clients of sign-in are exactly `clients`, by client_id.
  defp mock_fetch(clients), do: stub(ClientsMock, :fetch, &Map.fetch(clients, &1))

  defp mock_no_fetch, do: expect(ClientsMock, :fetch, 0, fn _client_id -> :error end)

  defp mock_now(now), do: stub(Ehos.ClockMock, :utc_now, fn -> now end)
end
