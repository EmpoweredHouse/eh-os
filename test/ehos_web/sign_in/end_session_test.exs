defmodule EhosWeb.SignIn.EndSessionTest do
  # D-64, *Signing out*: RP-Initiated Logout, and signing out of the console, end every client's
  # sign-in of that browser's session. Clients come from Ehos.SignIn.ClientsMock.
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Hammox

  alias Attesto.Secret
  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Credentials
  alias Ehos.Repo
  alias Ehos.SignIn.{Client, ClientsMock}
  alias Ehos.SignInSessions.RefreshToken

  @moduletag evidence: "D-64"

  @verifier String.duplicate("v", 43)
  @assertion_type "urn:ietf:params:oauth:client-assertion-type:jwt-bearer"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    production = environment_fixture(%{name: "production-#{System.unique_integer([:positive])}"})
    version = submit_manifest!(administrator)
    {:ok, _} = put_in_force(Scope.for_person(administrator), version, production)
    name = Repo.get!(Application, version.application_id).name

    own = "#{name}/#{production.name}"
    address = "https://#{name}.#{production.name}.ehos.test"

    clients =
      for {client_id, host} <- [
            {own, address},
            {"pages/#{production.name}", "https://pages.ehos.test"}
          ] do
        key = JOSE.JWK.generate_key({:okp, :Ed25519})
        {_modules, public} = key |> JOSE.JWK.to_public() |> JOSE.JWK.to_map()

        client = %Client{
          client_id: client_id,
          redirect_uri: host <> "/auth/ehos/callback",
          post_logout_redirect_uri: host <> "/",
          jwks: %{"keys" => [Map.put(public, "alg", "Ed25519")]},
          own: if(client_id == own, do: own),
          resources: %{address => own}
        }

        {client, key}
      end

    by_id = Map.new(clients, fn {client, _key} -> {client.client_id, client} end)
    mock_fetch(by_id)

    grace = person_fixture()

    bind_role(
      grace,
      "office.accountant",
      {:application, version.application_id, production.id}
    )

    [ledger, pages] = clients
    %{grace: grace, ledger: ledger, pages: pages, address: address}
  end

  ## Helpers

  # Signs `{client, key}` in on `browser`, a conn carrying the console's session: the browser after
  # the authorization endpoint, and the token response.
  defp sign_in(browser, {client, key}, context) do
    challenge = Base.url_encode64(:crypto.hash(:sha256, @verifier), padding: false)

    query =
      URI.encode_query(%{
        "response_type" => "code",
        "client_id" => client.client_id,
        "redirect_uri" => client.redirect_uri,
        "scope" => "openid",
        "state" => "s",
        "nonce" => "n",
        "code_challenge" => challenge,
        "code_challenge_method" => "S256",
        "resource" => context.address
      })

    browser = get(browser, "/oauth/authorize?" <> query)

    %{"code" => code} =
      browser |> redirected_to(302) |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()

    body =
      token(
        {client, key},
        %{
          "grant_type" => "authorization_code",
          "code" => code,
          "redirect_uri" => client.redirect_uri,
          "code_verifier" => @verifier,
          "resource" => context.address
        }
      )
      |> json_response(200)

    {browser, body}
  end

  defp token({client, key}, params) do
    now = System.os_time(:second)

    claims = %{
      "iss" => client.client_id,
      "sub" => client.client_id,
      "aud" => Credentials.issuer() <> "/oauth/token",
      "jti" => Ecto.UUID.generate(),
      "iat" => now,
      "exp" => now + 60
    }

    {_modules, map} = JOSE.JWK.to_map(key)
    {:ok, assertion, _claims} = Joken.encode_and_sign(claims, Joken.Signer.create("Ed25519", map))

    build_conn()
    |> put_req_header("content-type", "application/x-www-form-urlencoded")
    |> post(
      "/oauth/token",
      URI.encode_query(
        Map.merge(params, %{
          "client_assertion_type" => @assertion_type,
          "client_assertion" => assertion
        })
      )
    )
  end

  # Whether the sign-in `body` started still lives, asked without using its refresh token: revoking
  # a family removes its rows.
  defp alive?(body), do: Repo.get(RefreshToken, Secret.hash(body["refresh_token"])) != nil

  defp renew(signed_in, body),
    do:
      token(signed_in, %{
        "grant_type" => "refresh_token",
        "refresh_token" => body["refresh_token"]
      })

  defp end_session(browser, params),
    do: get(browser, "/oauth/end_session?" <> URI.encode_query(params))

  defp signed_in_to_console?(browser),
    do: browser |> get(~p"/account/profile") |> Map.get(:status) == 200

  defp log_in_with_token(conn, token), do: init_test_session(conn, %{person_token: token})

  # The browser's session, as the console's pipeline gives it to PersonAuth.
  defp as_signed_in(browser, person) do
    build_conn()
    |> Map.replace!(:secret_key_base, EhosWeb.Endpoint.config(:secret_key_base))
    |> init_test_session(%{person_token: get_session(browser, :person_token)})
    |> Plug.Conn.assign(:current_scope, Scope.for_person(person))
  end

  # A browser signed in to the console, and to both clients through EHOS.
  defp both(context) do
    browser = log_in_person(build_conn(), context.grace)
    {browser, ledger} = sign_in(browser, context.ledger, context)
    {browser, pages} = sign_in(browser, context.pages, context)
    {browser, ledger, pages}
  end

  ## With a hint

  describe "a request with the ID token of the person signed in" do
    test "signs the browser out of EHOS and of every client, and returns to the client",
         context do
      {browser, ledger, pages} = both(context)
      {client, _key} = context.ledger

      browser =
        end_session(browser, %{
          "id_token_hint" => ledger["id_token"],
          "post_logout_redirect_uri" => client.post_logout_redirect_uri,
          "state" => "after"
        })

      assert redirected_to(browser, 302) == client.post_logout_redirect_uri <> "?state=after"
      refute alive?(ledger)
      refute alive?(pages)

      assert context.ledger |> renew(ledger) |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "unknown refresh token"
             }

      refute signed_in_to_console?(browser)
    end

    test "without a return address, ends on EHOS's own page", context do
      {browser, ledger, _pages} = both(context)

      browser = end_session(browser, %{"id_token_hint" => ledger["id_token"]})

      assert redirected_to(browser, 302) == ~p"/oauth/end_session/done"

      done = browser |> get(~p"/oauth/end_session/done") |> html_response(200)
      assert done =~ ~s(id="signed-out")
      # #830: the page an application's person ends on leads nowhere else.
      refute done =~ ~s(id="sidebar")
      refute done =~ ~s(id="log-in")

      refute alive?(ledger)
    end

    test "leaves the person's sign-ins on another browser", context do
      {browser, ledger, _pages} = both(context)
      {_other_browser, elsewhere, _} = both(context)

      end_session(browser, %{"id_token_hint" => ledger["id_token"]})

      refute alive?(ledger)
      assert alive?(elsewhere)
    end

    test "spends the codes the session was issued and no client exchanged", context do
      {client, _key} = context.ledger
      browser = log_in_person(build_conn(), context.grace)
      {browser, ledger} = sign_in(browser, context.ledger, context)

      challenge = Base.url_encode64(:crypto.hash(:sha256, @verifier), padding: false)

      query =
        URI.encode_query(%{
          "response_type" => "code",
          "client_id" => client.client_id,
          "redirect_uri" => client.redirect_uri,
          "scope" => "openid",
          "state" => "s",
          "nonce" => "n",
          "code_challenge" => challenge,
          "code_challenge_method" => "S256"
        })

      browser = get(browser, "/oauth/authorize?" <> query)

      %{"code" => code} =
        browser |> redirected_to(302) |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()

      end_session(browser, %{"id_token_hint" => ledger["id_token"]})

      exchange = %{
        "grant_type" => "authorization_code",
        "code" => code,
        "redirect_uri" => client.redirect_uri,
        "code_verifier" => @verifier
      }

      assert context.ledger |> token(exchange) |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "invalid grant"
             }
    end
  end

  ## Without a hint

  describe "a request that does not prove it is the person's" do
    test "signs nobody out until the person confirms on EHOS's page", context do
      {browser, ledger, pages} = both(context)
      {client, _key} = context.ledger

      page =
        end_session(browser, %{
          "client_id" => client.client_id,
          "post_logout_redirect_uri" => client.post_logout_redirect_uri,
          "state" => "after"
        })

      assert html_response(page, 200) =~ ~s(id="sign-out-confirm-form")
      assert alive?(ledger)
      assert signed_in_to_console?(browser)

      confirmed =
        post(browser, ~p"/oauth/end_session", %{
          "client_id" => client.client_id,
          "post_logout_redirect_uri" => client.post_logout_redirect_uri,
          "state" => "after"
        })

      # 303 to a page of EHOS's own that leaves by itself: a redirect to the application after the
      # form would be refused by the console's form-action 'self'.
      assert confirmed.status == 303
      done = redirected_to(confirmed, 303)
      assert "/oauth/end_session/done?" <> _query = done
      document = build_conn() |> get(done) |> html_response(200) |> LazyHTML.from_document()
      return_to = client.post_logout_redirect_uri <> "?state=after"

      assert document
             |> LazyHTML.query(~s(meta[http-equiv="refresh"]))
             |> LazyHTML.attribute("content") ==
               ["0;url=" <> return_to]

      assert document |> LazyHTML.query("#signed-out-return") |> LazyHTML.attribute("href") == [
               return_to
             ]

      refute alive?(ledger)
      refute alive?(pages)
      refute signed_in_to_console?(browser)
    end

    test "the page it ends on checks the return address again", context do
      params = %{
        "client_id" => elem(context.ledger, 0).client_id,
        "post_logout_redirect_uri" => "https://elsewhere.ehos.test/"
      }

      document =
        build_conn()
        |> get(~p"/oauth/end_session/done?#{params}")
        |> html_response(200)
        |> LazyHTML.from_document()

      assert document |> LazyHTML.query(~s(meta[http-equiv="refresh"])) |> Enum.empty?()
      assert document |> LazyHTML.query("#signed-out-return") |> Enum.empty?()
    end

    test "with an ID token of this session issued before the person last signed in, asks too",
         context do
      {browser, ledger, _pages} = both(context)

      # The person signs in again on this browser, later: the old ID token no longer proves the
      # request is theirs.
      later = DateTime.add(DateTime.utc_now(:second), 60)
      token = get_session(browser, :person_token)

      Repo.update_all(
        from(t in Ehos.Accounts.PersonToken, where: t.token == ^token),
        set: [authenticated_at: later]
      )

      page = end_session(browser, %{"id_token_hint" => ledger["id_token"]})

      assert html_response(page, 200) =~ ~s(id="sign-out-confirm-form")
      assert alive?(ledger)
    end

    # #830: an application's person may meet the confirmation: it is bare, and leads back.
    test "asks on a bare page naming the application, with a way back to it", context do
      {client, _key} = context.ledger
      {browser, _ledger, _pages} = both(context)
      {_elsewhere, theirs, _} = both(context)

      page =
        browser
        |> end_session(%{"id_token_hint" => theirs["id_token"]})
        |> html_response(200)
        |> LazyHTML.from_document()

      [name, environment] = String.split(client.client_id, "/")

      assert page |> LazyHTML.query("#sign-out-confirm") |> LazyHTML.text() =~
               "A request to sign you out names #{name} in #{environment}."

      assert page |> LazyHTML.query("#sidebar") |> Enum.empty?()

      assert page |> LazyHTML.query("#sign-out-back") |> LazyHTML.attribute("href") ==
               [client.post_logout_redirect_uri]
    end

    test "with an ID token of the same person from another browser's session, asks too",
         context do
      {browser, ledger, _pages} = both(context)
      {_elsewhere, theirs, _} = both(context)

      page = end_session(browser, %{"id_token_hint" => theirs["id_token"]})

      assert html_response(page, 200) =~ ~s(id="sign-out-confirm-form")
      assert alive?(ledger)
    end

    test "with the ID token of another person, asks too", context do
      {browser, _ledger, _pages} = both(context)
      other = person_fixture()

      {_their_browser, theirs} =
        sign_in(log_in_person(build_conn(), context.grace), context.ledger, context)

      # Grace's ID token, presented in a browser where someone else is signed in.
      page =
        build_conn()
        |> log_in_person(other)
        |> end_session(%{"id_token_hint" => theirs["id_token"]})

      assert html_response(page, 200) =~ ~s(id="sign-out-confirm-form")
      assert alive?(theirs)
      assert signed_in_to_console?(browser)
    end

    test "with nobody signed in, returns to the client at once", context do
      {client, _key} = context.ledger

      conn =
        end_session(build_conn(), %{
          "client_id" => client.client_id,
          "post_logout_redirect_uri" => client.post_logout_redirect_uri
        })

      assert redirected_to(conn, 302) == client.post_logout_redirect_uri
    end
  end

  ## Requests EHOS refuses

  describe "a request EHOS refuses on its page, signing nobody out" do
    test "a return address other than the client's derived one", context do
      {browser, ledger, _pages} = both(context)

      for uri <- [
            "https://elsewhere.ehos.test/",
            elem(context.ledger, 0).post_logout_redirect_uri <> "?x=1"
          ] do
        conn =
          end_session(browser, %{
            "id_token_hint" => ledger["id_token"],
            "post_logout_redirect_uri" => uri
          })

        assert html_response(conn, 400) =~ ~s(data-refusal="invalid_post_logout_redirect_uri")
        assert get_resp_header(conn, "location") == []
      end

      assert alive?(ledger)
    end

    test "a return address with no client to derive it from", context do
      {browser, _ledger, _pages} = both(context)

      conn =
        end_session(browser, %{
          "post_logout_redirect_uri" => elem(context.ledger, 0).post_logout_redirect_uri
        })

      assert html_response(conn, 400) =~ ~s(data-refusal="invalid_post_logout_redirect_uri")
    end

    test "a credential presented as the hint", context do
      {browser, ledger, _pages} = both(context)

      conn = end_session(browser, %{"id_token_hint" => ledger["access_token"]})

      assert html_response(conn, 400) =~ ~s(data-refusal="invalid_id_token_hint")
      assert alive?(ledger)
    end

    test "a hint for one client beside another's client_id, and a forged hint", context do
      {browser, ledger, _pages} = both(context)
      {pages_client, _key} = context.pages
      [header, payload, _signature] = String.split(ledger["id_token"], ".")

      for params <- [
            %{"id_token_hint" => ledger["id_token"], "client_id" => pages_client.client_id},
            %{"id_token_hint" => header <> "." <> payload <> ".AAAA"}
          ] do
        assert html_response(end_session(browser, params), 400) =~
                 ~s(data-refusal="invalid_id_token_hint")
      end

      assert alive?(ledger)
    end

    test "an unknown client named with a return address" do
      conn =
        end_session(build_conn(), %{
          "client_id" => "elsewhere/production",
          "post_logout_redirect_uri" => "https://elsewhere.ehos.test/"
        })

      assert html_response(conn, 400) =~ ~s(data-refusal="unknown_client")
    end

    test "a request naming a parameter twice", context do
      {browser, ledger, _pages} = both(context)
      query = URI.encode_query(%{"id_token_hint" => ledger["id_token"]}) <> "&state=a&state=b"

      assert html_response(get(browser, "/oauth/end_session?" <> query), 400) =~
               ~s(data-refusal="repeated_parameter")

      assert alive?(ledger)
    end

    # #168: an empty pair names nothing, as at the authorization endpoint.
    test "not a request with an empty pair", context do
      {browser, ledger, _pages} = both(context)
      {client, _key} = context.ledger

      query =
        URI.encode_query(%{
          "id_token_hint" => ledger["id_token"],
          "post_logout_redirect_uri" => client.post_logout_redirect_uri
        }) <> "&&state=after&&"

      browser = get(browser, "/oauth/end_session?&&" <> query)

      assert redirected_to(browser, 302) == client.post_logout_redirect_uri <> "?state=after"
      refute alive?(ledger)
    end
  end

  describe "a client gone since its ID token was issued" do
    test "still signs the person out, to EHOS's page", context do
      {browser, ledger, _pages} = both(context)
      mock_fetch(%{})

      conn = end_session(browser, %{"id_token_hint" => ledger["id_token"]})

      assert redirected_to(conn, 302) == ~p"/oauth/end_session/done"
      refute alive?(ledger)
    end
  end

  ## The browser's session

  describe "the session's sign-in id" do
    test "is named in the ID token, and kept with the console's session token", context do
      {browser, ledger, _pages} = both(context)
      {:ok, claims} = Joken.peek_claims(ledger["id_token"])

      assert is_binary(claims["sid"])

      assert Ehos.Accounts.session_sign_in_sid(get_session(browser, :person_token)) ==
               claims["sid"]
    end

    test "survives the session's token being reissued, and a sign-in again by the same person",
         context do
      {browser, ledger, _pages} = both(context)
      %{"sid" => sid} = ledger["id_token"] |> Joken.peek_claims() |> elem(1)

      again =
        browser
        |> as_signed_in(context.grace)
        |> EhosWeb.PersonAuth.log_in_person(Ehos.Accounts.authenticated(context.grace, :password))

      assert Ehos.Accounts.session_sign_in_sid(get_session(again, :person_token)) == sid
      assert alive?(ledger)
    end

    test "ends when another person signs in on the browser", context do
      {browser, ledger, pages} = both(context)

      browser
      |> as_signed_in(context.grace)
      |> EhosWeb.PersonAuth.log_in_person(
        Ehos.Accounts.authenticated(person_fixture(), :password)
      )

      refute alive?(ledger)
      refute alive?(pages)
    end

    test "is reissued with the session's token, and its older tokens end with it", context do
      {browser, ledger, _pages} = both(context)
      old = get_session(browser, :person_token)
      sid = Ehos.Accounts.session_sign_in_sid(old)

      # What maybe_reissue_person_session_token does once a token is a week old.
      {:ok, reissued} = Ehos.Accounts.reissue_person_session_token(old)
      assert Ehos.Accounts.session_sign_in_sid(reissued) == sid

      build_conn() |> log_in_with_token(reissued) |> delete(~p"/people/log-out")

      refute alive?(ledger)
      assert Ehos.Accounts.get_person_by_session_token(old) == nil
    end

    @tag evidence: "FM-20"
    test "ends on every browser when the person is disabled", context do
      {_browser, ledger, _pages} = both(context)
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")

      {:ok, _} = Ehos.Accounts.disable_person(Scope.for_person(administrator), context.grace)

      refute alive?(ledger)
    end

    test "a session whose token names no sign-in id is asked to sign in", context do
      browser = log_in_person(build_conn(), context.grace)
      token = get_session(browser, :person_token)

      Repo.update_all(from(t in Ehos.Accounts.PersonToken, where: t.token == ^token),
        set: [sign_in_sid: nil]
      )

      {client, _key} = context.ledger
      challenge = Base.url_encode64(:crypto.hash(:sha256, @verifier), padding: false)

      query =
        URI.encode_query(%{
          "response_type" => "code",
          "client_id" => client.client_id,
          "redirect_uri" => client.redirect_uri,
          "scope" => "openid",
          "state" => "s",
          "nonce" => "n",
          "code_challenge" => challenge,
          "code_challenge_method" => "S256"
        })

      assert redirected_to(get(browser, "/oauth/authorize?" <> query)) == ~p"/people/log-in"
    end

    test "refuses a renewal under way when the session ended", context do
      {browser, ledger, _pages} = both(context)
      sid = Ehos.Accounts.session_sign_in_sid(get_session(browser, :person_token))
      Repo.insert!(%Ehos.SignInSessions.EndedSession{sid: sid, ended_at: System.os_time(:second)})

      assert context.ledger |> renew(ledger) |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "the session signed out"
             }
    end

    @tag evidence: "FM-20"
    test "ends on every browser when the person changes their password", context do
      {_browser, ledger, _pages} = both(context)
      {_elsewhere, theirs, _} = both(context)

      {:ok, _changed} =
        Ehos.Accounts.update_person_password(Scope.for_person(context.grace), %{
          password: "a new password, long enough"
        })

      refute alive?(ledger)
      refute alive?(theirs)
    end

    test "refuses an exchange under way when the session ended", context do
      {client, _key} = context.ledger
      browser = log_in_person(build_conn(), context.grace)
      challenge = Base.url_encode64(:crypto.hash(:sha256, @verifier), padding: false)

      query =
        URI.encode_query(%{
          "response_type" => "code",
          "client_id" => client.client_id,
          "redirect_uri" => client.redirect_uri,
          "scope" => "openid",
          "state" => "s",
          "nonce" => "n",
          "code_challenge" => challenge,
          "code_challenge_method" => "S256"
        })

      browser = get(browser, "/oauth/authorize?" <> query)

      %{"code" => code} =
        browser |> redirected_to(302) |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()

      # As if the sign-out committed after the exchange took its code: the session is marked
      # ended, the code still unspent.
      sid = Ehos.Accounts.session_sign_in_sid(get_session(browser, :person_token))
      Repo.insert!(%Ehos.SignInSessions.EndedSession{sid: sid, ended_at: System.os_time(:second)})

      exchange = %{
        "grant_type" => "authorization_code",
        "code" => code,
        "redirect_uri" => client.redirect_uri,
        "code_verifier" => @verifier
      }

      assert context.ledger |> token(exchange) |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "the session signed out"
             }
    end
  end

  ## Signing out of the console

  describe "signing out of the console" do
    test "ends every client's sign-in of that browser's session", context do
      {browser, ledger, pages} = both(context)

      signed_out = delete(browser, ~p"/people/log-out")

      assert redirected_to(signed_out) == ~p"/"
      refute alive?(ledger)
      refute alive?(pages)
    end
  end

  # The clients of sign-in are exactly `clients`, by client_id.
  defp mock_fetch(clients), do: stub(ClientsMock, :fetch, &Map.fetch(clients, &1))
end
