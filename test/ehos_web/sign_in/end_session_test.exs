defmodule EhosWeb.SignIn.EndSessionTest do
  # D-64, *Signing out*: RP-Initiated Logout, and signing out of the console, end every client's
  # sign-in of that browser's session. Clients come from Ehos.SignIn.ClientsMock.
  use EhosWeb.ConnCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Mox

  alias Attesto.Secret
  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.Application
  alias Ehos.Credentials
  alias Ehos.Repo
  alias Ehos.SignIn.{Client, ClientsMock, RefreshToken}

  @moduletag evidence: "D-64"

  @verifier String.duplicate("v", 43)
  @assertion_type "urn:ietf:params:oauth:client-assertion-type:jwt-bearer"

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    production = environment_fixture(%{name: "production-#{System.unique_integer([:positive])}"})
    version = submit_manifest!(administrator)
    {:ok, _} = Applications.activate(Scope.for_person(administrator), version, production)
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
    stub(ClientsMock, :fetch, &Map.fetch(by_id, &1))

    grace = person_fixture()

    bind_role(
      grace,
      "taxvision.accountant",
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
    do: browser |> get(~p"/people/settings") |> Map.get(:status) == 200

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
      assert %{"error" => "invalid_grant"} = context.ledger |> renew(ledger) |> json_response(400)
      refute signed_in_to_console?(browser)
    end

    test "without a return address, ends on EHOS's own page", context do
      {browser, ledger, _pages} = both(context)

      browser = end_session(browser, %{"id_token_hint" => ledger["id_token"]})

      assert redirected_to(browser, 302) == ~p"/oauth/end_session/done"

      assert browser |> get(~p"/oauth/end_session/done") |> html_response(200) =~
               ~s(id="signed-out")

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

      assert %{"error" => "invalid_grant"} =
               context.ledger |> token(exchange) |> json_response(400)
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

      assert redirected_to(confirmed, 302) == client.post_logout_redirect_uri <> "?state=after"
      refute alive?(ledger)
      refute alive?(pages)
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

    test "an unknown client" do
      conn = end_session(build_conn(), %{"client_id" => "elsewhere/production"})
      assert html_response(conn, 400) =~ ~s(data-refusal="unknown_client")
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
end
