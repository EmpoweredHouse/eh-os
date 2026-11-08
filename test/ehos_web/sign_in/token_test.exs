defmodule EhosWeb.SignIn.TokenTest do
  # D-64, D-66: the token endpoint and userinfo. Clients come from Ehos.SignIn.ClientsMock,
  # stubbed in this test's process, which the endpoint runs in.
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import EhosWeb.SignInFlow
  import Hammox

  alias Attesto.Secret
  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding
  alias Ehos.Credentials
  alias Ehos.Repo
  alias Ehos.SignIn
  alias Ehos.SignIn.{Client, ClientAssertion, ClientsMock}
  alias Ehos.SignInSessions.{Code, RefreshToken}
  alias EhosWeb.Plugs.TokenBody

  @moduletag evidence: "D-64"

  setup do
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

    own = "#{own_name}/#{production.name}"
    other = "#{other_name}/#{production.name}"
    own_address = "https://#{own_name}.#{production.name}.ehos.test"
    other_address = "https://#{other_name}.#{production.name}.ehos.test"

    key = JOSE.JWK.generate_key({:okp, :Ed25519})
    {_modules, public} = key |> JOSE.JWK.to_public() |> JOSE.JWK.to_map()

    client = %Client{
      client_id: own,
      redirect_uri: own_address <> "/auth/ehos/callback",
      post_logout_redirect_uri: own_address <> "/",
      jwks: %{"keys" => [Map.put(public, "alg", "Ed25519")]},
      own: own,
      resources: %{own_address => own, other_address => other}
    }

    # A second client, another workload of the same environment, with a key of its own.
    other_key = JOSE.JWK.generate_key({:okp, :Ed25519})
    {_modules, other_public} = other_key |> JOSE.JWK.to_public() |> JOSE.JWK.to_map()

    other_client = %Client{
      client
      | client_id: "pages/#{production.name}",
        jwks: %{"keys" => [Map.put(other_public, "alg", "Ed25519")]},
        own: nil
    }

    mock_fetch(%{own => client, other_client.client_id => other_client})

    grace = person_fixture()

    bind_role(
      grace,
      "office.accountant",
      {:application, own_version.application_id, production.id}
    )

    %{
      client: client,
      key: key,
      other_client: other_client,
      other_key: other_key,
      grace: grace,
      own: own,
      other: other,
      own_address: own_address,
      other_address: other_address,
      own_application: own_version.application_id,
      other_application: other_version.application_id,
      other_role: "#{other_name}.accountant",
      production: production
    }
  end

  ## Helpers

  # A body as a client could send it: the parameters, then `repeated` as more pairs.
  defp twice(params, repeated) do
    body = URI.encode_query(params) <> "&" <> URI.encode_query(repeated)

    build_conn()
    |> put_req_header("content-type", "application/x-www-form-urlencoded")
    |> post("/oauth/token", body)
  end

  defp exchange_params(context, code) do
    Map.merge(client_auth(context), %{
      "grant_type" => "authorization_code",
      "code" => code,
      "redirect_uri" => context.client.redirect_uri,
      "code_verifier" => verifier()
    })
  end

  defp claims(token) do
    {:ok, header} = Joken.peek_header(token)
    {:ok, claims} = Joken.peek_claims(token)
    {header, claims}
  end

  defp issuances(outcome) do
    Repo.all(
      from e in Event,
        where: e.action == "credential.issue" and e.outcome == ^outcome,
        order_by: e.occurred_at
    )
  end

  defp row(refresh_token), do: Repo.get(RefreshToken, Secret.hash(refresh_token))

  ## The code exchange

  describe "the code exchange" do
    test "returns EHOS's credential, an ID token and a refresh token, uncached", context do
      conn = exchange(context, code(context))
      body = json_response(conn, 200)

      assert %{"token_type" => "Bearer", "expires_in" => 600, "scope" => "openid"} = body
      assert get_resp_header(conn, "cache-control") == ["no-store"]

      {header, credential} = claims(body["access_token"])
      assert header["alg"] == "Ed25519"
      assert credential["aud"] == context.own
      assert credential["sub"] == context.grace.id
      assert credential["client_id"] == context.client.client_id
      assert credential["cap"] != []
      assert {:ok, _claims} = Credentials.verify(body["access_token"], context.own)

      assert is_binary(body["refresh_token"]) and row(body["refresh_token"])
    end

    test "the ID token names the client, the nonce and the sign-in, and carries neither cap nor at_hash",
         context do
      body = signed_in(context)

      {header, id_token} = claims(body["id_token"])
      assert header["alg"] == "Ed25519"
      assert id_token["iss"] == Credentials.issuer()
      assert id_token["aud"] == context.client.client_id
      assert id_token["nonce"] == "the-nonce"
      assert is_integer(id_token["auth_time"])
      assert id_token["exp"] == id_token["iat"] + Credentials.lifetime_seconds()
      # Its aud equals a credential's here: what keeps it from serving as one is the missing cap,
      # which eh_os_contract_auth requires (D-64).
      refute Map.has_key?(id_token, "cap")
      refute Map.has_key?(id_token, "at_hash")

      # It verifies against EHOS's keys, by their own algorithm name (D-66).
      config =
        Attesto.Config.new(
          issuer: Credentials.issuer(),
          audience: Credentials.issuer(),
          keystore: Ehos.SignIn.Keystore,
          principal_kinds: [Attesto.PrincipalKind.new("person", "person_")]
        )

      assert {:ok, %{"sub" => sub}} =
               Attesto.IDToken.verify(config, body["id_token"],
                 client_id: context.client.client_id,
                 nonce: "the-nonce"
               )

      assert sub == context.grace.id
    end

    @tag evidence: "FM-21"
    test "the credential's issuance is recorded, naming the client", context do
      signed_in(context)

      assert [event] = issuances(:allowed)
      assert event.subject_id == context.grace.id
      assert event.via == :api
      assert event.details["client_id"] == context.client.client_id
      assert event.details["audience"] == context.own
    end

    test "a person with a role only in another application of the granted set gets that one's credential",
         context do
      other = person_fixture()

      bind_role(
        other,
        context.other_role,
        {:application, context.other_application, context.production.id}
      )

      body =
        context
        |> exchange(code(context, other, %{"resource" => context.other_address}))
        |> json_response(200)

      assert {_header, %{"aud" => aud}} = claims(body["access_token"])
      assert aud == context.other
    end

    # D-70: an agreement withdrawn after the code was issued takes the application out of the
    # client's resources, and an exchange naming no application no longer picks it.
    @tag evidence: "D-70"
    test "an application taken out of the client's resources since the code is never picked",
         context do
      other = person_fixture()

      bind_role(
        other,
        context.other_role,
        {:application, context.other_application, context.production.id}
      )

      code = code(context, other, %{"resource" => context.other_address})
      withdrawn = %{context.client | resources: %{context.own_address => context.own}}

      mock_fetch(%{context.own => withdrawn})

      # Its own application is all that is left, where the person holds no role.
      response = exchange(context, code)
      assert response.status != 200

      refute Repo.exists?(
               from e in Event, where: e.action == "credential.issue" and e.outcome == :allowed
             )
    end

    test "a resource outside the sign-in's granted set is invalid_target", context do
      # D-88: every application the client may get is in the granted set.
      conn = exchange(context, code(context), %{"resource" => "https://elsewhere.ehos.test"})

      assert json_response(conn, 400) == %{
               "error" => "invalid_target",
               "error_description" => "not in the sign-in's granted set"
             }
    end

    @tag evidence: "D-88"
    test "an exchange naming nothing never falls back to an application the request did not name",
         context do
      bind_role(
        context.grace,
        context.other_role,
        {:application, context.other_application, context.production.id}
      )

      code = code(context)

      # The role in the client's own application goes before the code is exchanged: the other
      # application is in the granted set (D-88), but the request named only the client's own.
      Repo.delete_all(
        from b in RoleBinding,
          where:
            b.principal_id == ^context.grace.id and b.application_id == ^context.own_application
      )

      assert exchange(context, code).status == 400

      refute Repo.exists?(
               from e in Event, where: e.action == "credential.issue" and e.outcome == :allowed
             )
    end

    @tag evidence: "D-88"
    test "the granted set holds the applications named first, then the others agreed, sorted",
         context do
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")
      admin = Scope.for_person(administrator)

      # Sorts before the other application, which the request names.
      first_name = "a#{System.unique_integer([:positive])}"
      version = submit_manifest!(administrator, rename_manifest(manifest_fixture(), first_name))
      {:ok, _} = put_in_force(admin, version, context.production)
      first = "#{first_name}/#{context.production.name}"
      first_address = "https://#{first_name}.#{context.production.name}.ehos.test"

      client = %{
        context.client
        | resources: Map.put(context.client.resources, first_address, first)
      }

      mock_fetch(%{context.own => client})

      code = code(context, nil, %{"resource" => context.other_address})

      {:ok, grant} =
        Attesto.AuthorizationCode.redeem(Ehos.SignIn.CodeStore, code, %{
          redirect_uri: context.client.redirect_uri,
          client_id: context.client.client_id,
          code_verifier: verifier()
        })

      assert grant.claims["granted"] == [context.own, context.other, first]
      assert grant.claims["requested"] == [context.own, context.other]
    end

    @tag evidence: "D-88"
    test "an application agreed after the sign-in is not in its granted set", context do
      bind_role(
        context.grace,
        context.other_role,
        {:application, context.other_application, context.production.id}
      )

      before = %{context.client | resources: %{context.own_address => context.own}}

      mock_fetch(%{context.own => before})

      body = signed_in(context)

      # Agreed now: the client may get it, but this sign-in was granted without it.
      mock_fetch(%{context.own => context.client})

      assert context
             |> refresh(body["refresh_token"], %{"resource" => context.other_address})
             |> json_response(400) == %{
               "error" => "invalid_target",
               "error_description" => "not in the sign-in's granted set"
             }

      # The next sign-in has it.
      renewed =
        context
        |> refresh(signed_in(context)["refresh_token"], %{"resource" => context.other_address})
        |> json_response(200)

      assert {_header, %{"aud" => aud}} = claims(renewed["access_token"])
      assert aud == context.other
    end

    @tag evidence: "D-81"
    test "EHOS's own address is never a resource of a sign-in, so its pages hold no credential for EHOS",
         context do
      conn = exchange(context, code(context), %{"resource" => Credentials.issuer()})

      assert json_response(conn, 400) == %{
               "error" => "invalid_target",
               "error_description" => "not in the sign-in's granted set"
             }

      body = signed_in(context)

      assert context
             |> refresh(body["refresh_token"], %{"resource" => Credentials.issuer()})
             |> json_response(400) == %{
               "error" => "invalid_target",
               "error_description" => "not in the sign-in's granted set"
             }
    end

    @tag evidence: "FM-16"
    test "a person whose role was removed since the code is refused, and the refusal recorded",
         context do
      code = code(context)
      Repo.delete_all(from b in RoleBinding, where: b.principal_id == ^context.grace.id)

      assert context |> exchange(code) |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "no role in any application of the sign-in"
             }

      assert [refused] = issuances(:refused)
      assert refused.details["client_id"] == context.client.client_id

      assert {refused.application_id, refused.environment_id} ==
               {context.own_application, context.production.id}
    end

    test "a wrong PKCE verifier is refused, and spends the code", context do
      code = code(context)

      assert context
             |> exchange(code, %{"code_verifier" => String.duplicate("w", 43)})
             |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "pkce failed"
             }

      assert context |> exchange(code) |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "invalid grant"
             }
    end

    test "a missing verifier and another redirect URI are refused", context do
      assert context |> exchange(code(context), %{"code_verifier" => ""}) |> json_response(400) ==
               %{"error" => "invalid_grant", "error_description" => "pkce failed"}

      # No verifier at all, against a code bound to a challenge, as every code a release issues is.
      no_verifier =
        context
        |> client_auth()
        |> Map.merge(%{
          "grant_type" => "authorization_code",
          "code" => code(context),
          "redirect_uri" => context.client.redirect_uri
        })

      assert no_verifier |> token() |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "pkce failed"
             }

      assert context
             |> exchange(code(context), %{
               "redirect_uri" => context.client.redirect_uri <> "?x=1"
             })
             |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "redirect uri mismatch"
             }
    end

    test "a code used twice is refused, and revokes the sign-in it started", context do
      code = code(context)
      first = context |> exchange(code) |> json_response(200)

      assert context |> exchange(code) |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "the code was used before"
             }

      assert context |> refresh(first["refresh_token"]) |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "unknown refresh token"
             }
    end

    @tag evidence: "FM-16"
    test "a resource of the granted set where the person has no role is invalid_target, recorded",
         context do
      code = code(context, nil, %{"resource" => context.other_address})

      assert context
             |> exchange(code, %{"resource" => context.other_address})
             |> json_response(400) == %{
               "error" => "invalid_target",
               "error_description" => "no role there"
             }

      assert [refused] = issuances(:refused)
      assert refused.details["audience"] == context.other
    end

    test "a code issued to one client is refused to another, and its sign-in stays the first's",
         context do
      code = code(context)
      body = context |> exchange(code) |> json_response(200)
      thief = %{context | client: context.other_client, key: context.other_key}

      assert thief
             |> exchange(code, %{"redirect_uri" => context.client.redirect_uri})
             |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "the code was used before"
             }

      assert json_response(refresh(context, body["refresh_token"]), 200)
    end

    test "a code from a sign-in past the absolute limit is refused", context do
      code = code(context)

      %Ehos.SignInSessions.Code{data: data} =
        Repo.get(Ehos.SignInSessions.Code, Secret.hash(code))

      past = System.os_time(:second) - 12 * 3600

      Repo.update_all(Ehos.SignInSessions.Code,
        set: [data: put_in(data, ["claims", "auth_time"], past)]
      )

      assert context |> exchange(code) |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "sign in expired"
             }
    end
  end

  ## The client

  describe "the client's assertion" do
    test "an expired, a replayed, and a foreign-signed assertion are each refused", context do
      now = System.os_time(:second)
      expired = client_auth(context, %{"iat" => now - 120, "exp" => now - 60})
      foreign = client_auth(context, %{key: JOSE.JWK.generate_key({:okp, :Ed25519})})
      once = client_auth(context)

      assert context |> exchange(code(context), expired) |> json_response(401) == %{
               "error" => "invalid_client",
               "error_description" => "client authentication failed"
             }

      assert context |> exchange(code(context), foreign) |> json_response(401) == %{
               "error" => "invalid_client",
               "error_description" => "client authentication failed"
             }

      assert json_response(exchange(context, code(context), once), 200)

      assert context |> exchange(code(context), once) |> json_response(401) == %{
               "error" => "invalid_client",
               "error_description" => "client authentication failed"
             }
    end

    # #162: no request prunes the used assertions; the pruner does, only once they expired more
    # than a minute ago. One replayed while it is valid meets its row, which the pruner keeps.
    test "a used assertion is refused again while it lives, its row kept by the pruner",
         context do
      jti = Ecto.UUID.generate()
      once = client_auth(context, %{"jti" => jti})

      assert json_response(exchange(context, code(context), once), 200)

      :ok = SignIn.Token.prune_client_assertions()
      assert Repo.exists?(from a in ClientAssertion, where: a.jti == ^jti)

      assert context |> exchange(code(context), once) |> json_response(401) == %{
               "error" => "invalid_client",
               "error_description" => "client authentication failed"
             }
    end

    # #162: one replayed after its row is gone is refused by its expiry, compared with the clock.
    test "a used assertion is refused once it expired, though its row is gone", context do
      jti = Ecto.UUID.generate()
      now = DateTime.utc_now()
      exp = DateTime.to_unix(now) + 5
      once = client_auth(context, %{"jti" => jti, "exp" => exp})
      mock_now(now)

      assert json_response(exchange(context, code(context), once), 200)

      mock_now(DateTime.from_unix!(exp))
      assert Repo.delete_all(from a in ClientAssertion, where: a.jti == ^jti) == {1, nil}

      assert context |> exchange(code(context), once) |> json_response(401) == %{
               "error" => "invalid_client",
               "error_description" => "client authentication failed"
             }
    end

    test "an assertion living longer than five minutes, or for another audience, is refused",
         context do
      now = System.os_time(:second)

      for overrides <- [
            %{"exp" => now + 600},
            %{"aud" => "https://elsewhere.ehos.test/oauth/token"}
          ] do
        assert context
               |> exchange(code(context), client_auth(context, overrides))
               |> json_response(401) == %{
                 "error" => "invalid_client",
                 "error_description" => "client authentication failed"
               }
      end
    end

    test "the issuer is accepted as the assertion's audience", context do
      assert json_response(
               exchange(
                 context,
                 code(context),
                 client_auth(context, %{"aud" => Credentials.issuer()})
               ),
               200
             )
    end

    test "an assertion or a code sent in the URL is not read", context do
      code = code(context)

      query =
        URI.encode_query(
          Map.merge(client_auth(context), %{
            "grant_type" => "authorization_code",
            "code" => code,
            "redirect_uri" => context.client.redirect_uri,
            "code_verifier" => verifier()
          })
        )

      assert build_conn() |> form("/oauth/token?" <> query, %{}) |> json_response(401) == %{
               "error" => "invalid_client",
               "error_description" => "private_key_jwt is required"
             }

      # Unread, the code is still unspent.
      assert json_response(exchange(context, code), 200)
    end

    test "an assertion whose jti EHOS cannot keep is refused", context do
      nul = client_auth(context, %{"jti" => "a" <> <<0>> <> "b"})

      assert context |> exchange(code(context), nul) |> json_response(401) == %{
               "error" => "invalid_client",
               "error_description" => "client authentication failed"
             }

      long = client_auth(context, %{"jti" => String.duplicate("j", 256)})

      assert context |> exchange(code(context), long) |> json_response(401) == %{
               "error" => "invalid_client",
               "error_description" => "client authentication failed"
             }
    end

    test "a request that is not a form is refused before it is read", context do
      body =
        Jason.encode!(
          Map.merge(client_auth(context), %{
            "grant_type" => "authorization_code",
            "code" => code(context)
          })
        )

      conn =
        build_conn()
        |> put_req_header("content-type", "application/json")
        |> post("/oauth/token", body)

      assert json_response(conn, 400) == %{
               "error" => "invalid_request",
               "error_description" => "a form body is required"
             }
    end

    test "a body of another media type that begins as a form's is not read as a form",
         context do
      # The parsers read `+json` as JSON, so EhosWeb.StorableText checked it as JSON.
      body = Jason.encode!(%{"a" => "&" <> URI.encode_query(exchange_params(context, "x"))})

      conn =
        build_conn()
        |> put_req_header("content-type", "application/x-www-form-urlencoded+json")
        |> post("/oauth/token", body)

      assert json_response(conn, 400) == %{
               "error" => "invalid_request",
               "error_description" => "a form body is required"
             }
    end

    test "a body longer than a token request needs is answered 413 in OAuth's JSON, uncached",
         context do
      code = code(context)
      padding = String.duplicate("p", TokenBody.max_bytes())
      params = context |> exchange_params(code) |> Map.put("padding", padding)

      # #168: as a client library reads an OAuth error, whatever it accepts.
      for accept <- ["application/json", "text/html", nil] do
        conn = if accept, do: put_req_header(build_conn(), "accept", accept), else: build_conn()
        conn = form(conn, "/oauth/token", params)

        assert %{"error" => "invalid_request", "error_description" => _} =
                 json_response(conn, 413)

        assert get_resp_header(conn, "cache-control") == ["no-store"]
        assert get_resp_header(conn, "www-authenticate") == []
        assert get_resp_header(conn, "connection") == ["close"]
      end

      # Nothing was read: the code is served once sent within the bound.
      assert %{"access_token" => _} =
               context |> exchange_params(code) |> token() |> json_response(200)
    end

    test "a body the parsers cannot decode, or that EHOS cannot store, is OAuth's 400",
         context do
      params = exchange_params(context, code(context))

      unstorable = "the request holds a NUL character, or bytes that are not UTF-8"

      for {type, body, description} <- [
            {"application/json", "{", "the request cannot be decoded"},
            {"application/x-www-form-urlencoded", "grant_type=%FF",
             "the request cannot be decoded"},
            {"application/x-www-form-urlencoded", URI.encode_query(params) <> "&state=%00",
             unstorable}
          ] do
        conn =
          build_conn()
          |> put_req_header("accept", "text/html")
          |> put_req_header("content-type", type)
          |> post("/oauth/token", body)

        assert json_response(conn, 400) == %{
                 "error" => "invalid_request",
                 "error_description" => description
               }

        assert get_resp_header(conn, "cache-control") == ["no-store"]
      end
    end

    test "a request without an assertion, or naming another client, is refused", context do
      code = code(context)

      assert build_conn()
             |> form("/oauth/token", %{"grant_type" => "authorization_code", "code" => code})
             |> json_response(401) == %{
               "error" => "invalid_client",
               "error_description" => "private_key_jwt is required"
             }

      assert context
             |> exchange(code, %{"client_id" => "elsewhere/production"})
             |> json_response(401) == %{
               "error" => "invalid_client",
               "error_description" => "client authentication failed"
             }
    end

    test "a client that is not a deployed workload × environment is refused", context do
      stranger = %{context | client: %{context.client | client_id: "elsewhere/production"}}

      params =
        Map.merge(client_auth(stranger), %{
          "grant_type" => "refresh_token",
          "refresh_token" => "x"
        })

      assert params |> token() |> json_response(401) == %{
               "error" => "invalid_client",
               "error_description" => "client authentication failed"
             }
    end

    test "a grant type EHOS does not serve is refused", context do
      for grant_type <- ["password", "urn:ietf:params:oauth:grant-type:device_code"] do
        params = Map.put(client_auth(context), "grant_type", grant_type)

        assert params |> token() |> json_response(400) == %{
                 "error" => "unsupported_grant_type",
                 "error_description" => "authorization_code, refresh_token or client_credentials"
               }
      end
    end

    @tag evidence: "D-81"
    test "client_credentials is refused to a client that does not read the people", context do
      params = Map.put(client_auth(context), "grant_type", "client_credentials")

      assert params |> token() |> json_response(400) == %{
               "error" => "unauthorized_client",
               "error_description" => "this client may not use client_credentials"
             }
    end
  end

  ## The request's parameters (#124)

  describe "a parameter sent twice" do
    test "is invalid_request, before the code or the assertion is read", context do
      code = code(context)
      params = exchange_params(context, code)

      for repeated <- [
            %{"grant_type" => "authorization_code"},
            %{"grant_type" => "refresh_token"},
            %{"client_assertion" => params["client_assertion"]},
            %{"client_assertion" => assertion(context, %{})},
            %{"code" => code}
          ] do
        assert params |> twice(repeated) |> json_response(400) == %{
                 "error" => "invalid_request",
                 "error_description" => "a parameter is sent more than once"
               }
      end

      # Neither was read: the same assertion and code are served once sent each once.
      assert %{"access_token" => _} = params |> token() |> json_response(200)
    end

    test "resource twice is invalid_target, not a credential for the last, the token kept",
         context do
      %{"refresh_token" => refresh_token} = signed_in(context)

      for resources <- [
            [context.own_address, context.other_address],
            [context.own_address, context.own_address]
          ] do
        params =
          Map.merge(client_auth(context), %{
            "grant_type" => "refresh_token",
            "refresh_token" => refresh_token,
            "resource" => hd(resources)
          })

        assert params |> twice(%{"resource" => List.last(resources)}) |> json_response(400) == %{
                 "error" => "invalid_target",
                 "error_description" => "one resource per request: a credential has one audience"
               }
      end

      assert %{"refresh_token" => _} = context |> refresh(refresh_token) |> json_response(200)
    end

    test "an empty segment is not a parameter sent twice", context do
      %{"refresh_token" => refresh_token} = signed_in(context)

      body =
        context
        |> client_auth()
        |> Map.merge(%{"grant_type" => "refresh_token", "refresh_token" => refresh_token})
        |> URI.encode_query()

      conn =
        build_conn()
        |> put_req_header("content-type", "application/x-www-form-urlencoded")
        |> post("/oauth/token", "&&" <> String.replace(body, "&", "&&") <> "&&")

      assert %{"refresh_token" => _} = json_response(conn, 200)
    end

    test "`=` is the name \"\" to the parser, so twice it is a parameter sent twice", context do
      %{"refresh_token" => refresh_token} = signed_in(context)

      params =
        Map.merge(client_auth(context), %{
          "grant_type" => "refresh_token",
          "refresh_token" => refresh_token
        })

      # The parser keeps the last, "", where a NUL in the first would be read past
      # EhosWeb.StorableText.
      assert build_conn()
             |> put_req_header("content-type", "application/x-www-form-urlencoded")
             |> post("/oauth/token", URI.encode_query(params) <> "&=%00&=")
             |> json_response(400) == %{
               "error" => "invalid_request",
               "error_description" => "a parameter is sent more than once"
             }
    end

    test "is refused at the token endpoint's path however it is encoded", context do
      %{"refresh_token" => refresh_token} = signed_in(context)

      params =
        Map.merge(client_auth(context), %{
          "grant_type" => "refresh_token",
          "refresh_token" => refresh_token,
          "resource" => context.own_address
        })

      body = URI.encode_query(params) <> "&resource=" <> URI.encode_www_form(context.own_address)

      for path <- ["/oauth/%74oken", "/%6Fauth/token"] do
        assert build_conn()
               |> put_req_header("content-type", "application/x-www-form-urlencoded")
               |> post(path, body)
               |> json_response(400) == %{
                 "error" => "invalid_target",
                 "error_description" => "one resource per request: a credential has one audience"
               }
      end
    end

    test "a name with brackets is invalid_request, not read as the parser reads it", context do
      %{"refresh_token" => refresh_token} = signed_in(context)

      params =
        Map.merge(client_auth(context), %{
          "grant_type" => "refresh_token",
          "refresh_token" => refresh_token
        })

      # The parser read `resource[]=B` as `resource`, and `refresh_token[]=x` as the last
      # `refresh_token`, hiding the first: each is refused, alone or after the plain name.
      for extra <- [
            "resource[]=#{URI.encode_www_form(context.other_address)}",
            "resource=#{URI.encode_www_form(context.own_address)}&resource[]=" <>
              URI.encode_www_form(context.other_address),
            "grant_type[]=authorization_code",
            "refresh_token[]=x"
          ] do
        assert build_conn()
               |> put_req_header("content-type", "application/x-www-form-urlencoded")
               |> post("/oauth/token", URI.encode_query(params) <> "&" <> extra)
               |> json_response(400) == %{
                 "error" => "invalid_request",
                 "error_description" => "no parameter has brackets in its name"
               }
      end

      assert %{"refresh_token" => _} = context |> refresh(refresh_token) |> json_response(200)
    end

    test "resource and another parameter twice is invalid_request", context do
      %{"refresh_token" => refresh_token} = signed_in(context)

      params =
        Map.merge(client_auth(context), %{
          "grant_type" => "refresh_token",
          "refresh_token" => refresh_token,
          "resource" => context.own_address
        })

      repeated = %{"resource" => context.own_address, "refresh_token" => refresh_token}

      assert params |> twice(repeated) |> json_response(400) == %{
               "error" => "invalid_request",
               "error_description" => "a parameter is sent more than once"
             }
    end
  end

  ## Renewal

  describe "renewal" do
    test "returns a new credential and a new refresh token, and the old one stops working",
         context do
      body = signed_in(context)
      renewed = context |> refresh(body["refresh_token"]) |> json_response(200)

      assert {_header, %{"aud" => aud, "client_id" => _client}} = claims(renewed["access_token"])
      assert aud == context.own
      assert renewed["refresh_token"] != body["refresh_token"]
    end

    # oidcc renews only with an ID token whose sub is the sign-in's, and refuses the response after
    # EHOS has rotated the refresh token: without one, every sign-in would end at its first renewal.
    test "returns an ID token for the same sign-in: iss, sub, aud, auth_time and sid kept, a new iat, no nonce",
         context do
      bind_role(
        context.grace,
        context.other_role,
        {:application, context.other_application, context.production.id}
      )

      body =
        context
        |> exchange(code(context, nil, %{"resource" => context.other_address}))
        |> json_response(200)

      {_header, first} = claims(body["id_token"])
      before = System.os_time(:second)

      renewed =
        context
        |> refresh(body["refresh_token"], %{"resource" => context.other_address})
        |> json_response(200)

      assert is_binary(renewed["id_token"]), "a renewal returned no ID token"
      {header, id_token} = claims(renewed["id_token"])
      assert header["alg"] == "Ed25519"

      assert Map.take(id_token, ~w(iss sub aud auth_time sid)) ==
               Map.take(first, ~w(iss sub aud auth_time sid))

      # aud stays the client's, whichever application the renewal's credential is for.
      assert id_token["iss"] == Credentials.issuer()
      assert id_token["aud"] == context.client.client_id
      assert is_binary(id_token["sid"])
      assert id_token["iat"] >= before
      assert id_token["exp"] == id_token["iat"] + Credentials.lifetime_seconds()
      refute Map.has_key?(id_token, "nonce")
      refute Map.has_key?(id_token, "at_hash")
      refute Map.has_key?(id_token, "cap")

      assert {:ok, %{"sub" => sub}} =
               Attesto.IDToken.verify(Ehos.SignIn.attesto_config(), renewed["id_token"],
                 client_id: context.client.client_id
               )

      assert sub == context.grace.id
    end

    test "a refresh token used twice revokes the sign-in", context do
      body = signed_in(context)
      renewed = context |> refresh(body["refresh_token"]) |> json_response(200)

      assert context |> refresh(body["refresh_token"]) |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "reuse detected"
             }

      assert context |> refresh(renewed["refresh_token"]) |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "unknown refresh token"
             }
    end

    test "a resource in the granted set where the person holds a role gets that one audience",
         context do
      bind_role(
        context.grace,
        context.other_role,
        {:application, context.other_application, context.production.id}
      )

      body =
        context
        |> exchange(code(context, nil, %{"resource" => context.other_address}))
        |> json_response(200)

      renewed =
        context
        |> refresh(body["refresh_token"], %{"resource" => context.other_address})
        |> json_response(200)

      assert {_header, %{"aud" => aud}} = claims(renewed["access_token"])
      assert aud == context.other
      assert Credentials.verify(renewed["access_token"], context.own) == {:error, :wrong_audience}
    end

    @tag evidence: "FM-21"
    test "a resource outside the granted set is invalid_target, recorded, and the refresh token is kept",
         context do
      body = signed_in(context)
      # D-88: every application the client may get is in the granted set, so only one it may not
      # get is outside it.
      elsewhere = "https://elsewhere.ehos.test"

      assert context
             |> refresh(body["refresh_token"], %{"resource" => elsewhere})
             |> json_response(400) == %{
               "error" => "invalid_target",
               "error_description" => "not in the sign-in's granted set"
             }

      assert [refused] = Repo.all(from e in Event, where: e.reason == "invalid_target")
      assert refused.details["resource"] == elsewhere
      assert json_response(refresh(context, body["refresh_token"]), 200)
    end

    @tag evidence: "FM-16"
    test "a granted resource where the person has no role is refused, recorded, and the token kept",
         context do
      body =
        context
        |> exchange(code(context, nil, %{"resource" => context.other_address}))
        |> json_response(200)

      assert context
             |> refresh(body["refresh_token"], %{"resource" => context.other_address})
             |> json_response(400) == %{
               "error" => "invalid_target",
               "error_description" => "no role there"
             }

      assert [refused] = issuances(:refused)
      assert refused.details["audience"] == context.other

      assert {refused.application_id, refused.environment_id} ==
               {context.other_application, context.production.id}

      assert json_response(refresh(context, body["refresh_token"]), 200)
    end

    @tag evidence: "FM-20"
    test "a binding removed while the session lives refuses the next renewal, recorded, the token kept",
         context do
      body = signed_in(context)
      Repo.delete_all(from b in RoleBinding, where: b.principal_id == ^context.grace.id)

      assert context |> refresh(body["refresh_token"]) |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "no role in the client's application"
             }

      assert [_refused] = issuances(:refused)

      # Kept: bound again, the same token renews.
      bind_role(
        context.grace,
        "office.accountant",
        {:application, context.own_application, context.production.id}
      )

      assert json_response(refresh(context, body["refresh_token"]), 200)
    end

    @tag evidence: "FM-20"
    test "a person disabled while the session lives is refused every renewal, recorded",
         context do
      body = signed_in(context)

      Repo.update_all(from(p in Accounts.Person, where: p.id == ^context.grace.id),
        set: [disabled_at: DateTime.utc_now()]
      )

      for resource <- [nil, context.own_address] do
        extra = if resource, do: %{"resource" => resource}, else: %{}

        assert context |> refresh(body["refresh_token"], extra) |> json_response(400) == %{
                 "error" => "invalid_grant",
                 "error_description" => "the person may not sign in"
               }
      end

      assert [first, second] = issuances(:refused)
      assert first.reason =~ "forbidden" and second.reason =~ "forbidden"
    end

    test "a client that is no application's must name the application it renews for", context do
      pages = %{context | client: context.other_client, key: context.other_key}
      code = code(pages, nil, %{"resource" => context.own_address})

      body =
        pages
        |> exchange(code, %{"redirect_uri" => context.client.redirect_uri})
        |> json_response(200)

      assert pages |> refresh(body["refresh_token"]) |> json_response(400) == %{
               "error" => "invalid_request",
               "error_description" => "resource is required: the client is no application's"
             }

      assert Repo.all(from e in Event, where: e.reason == "invalid_target") == []

      assert json_response(
               refresh(pages, body["refresh_token"], %{"resource" => context.own_address}),
               200
             )
    end

    test "an expired refresh token is refused as expired, before anything about the person",
         context do
      now = DateTime.utc_now()
      mock_now(now)
      body = signed_in(context)
      Repo.delete_all(from b in RoleBinding, where: b.principal_id == ^context.grace.id)
      mock_now(DateTime.add(now, 3600))

      assert context |> refresh(body["refresh_token"]) |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "expired"
             }

      assert issuances(:refused) == []
    end

    test "a refresh token idle past an hour is refused", context do
      now = DateTime.utc_now()
      mock_now(now)
      body = signed_in(context)
      assert row(body["refresh_token"]).expires_at == DateTime.to_unix(now) + 3600

      mock_now(DateTime.add(now, 3600))

      assert context |> refresh(body["refresh_token"]) |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "expired"
             }
    end

    test "a sign-in past its absolute limit renews no more, and its tokens never outlive it",
         context do
      body = signed_in(context)
      %RefreshToken{data: data} = row(body["refresh_token"])
      eleven_hours_ago = System.os_time(:second) - 11 * 3600 - 59 * 60

      Repo.update_all(
        from(t in RefreshToken, where: t.token_hash == ^Secret.hash(body["refresh_token"])),
        set: [data: %{data | "auth_time" => eleven_hours_ago}]
      )

      renewed = context |> refresh(body["refresh_token"]) |> json_response(200)
      assert row(renewed["refresh_token"]).expires_at <= eleven_hours_ago + 12 * 3600

      %RefreshToken{data: data} = row(renewed["refresh_token"])

      Repo.update_all(
        from(t in RefreshToken, where: t.token_hash == ^Secret.hash(renewed["refresh_token"])),
        set: [data: %{data | "auth_time" => System.os_time(:second) - 12 * 3600}]
      )

      assert context |> refresh(renewed["refresh_token"]) |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "sign in expired"
             }
    end

    test "another client's refresh token is refused", context do
      body = signed_in(context)
      Repo.update_all(RefreshToken, set: [data: %{"client_id" => "elsewhere/production"}])

      assert context |> refresh(body["refresh_token"]) |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "client mismatch"
             }
    end
  end

  ## Pruning

  # #138: what sign-in no longer needs is pruned by Ehos.SignIn.Pruner alone. A prune on the
  # request, after its transaction committed, could answer 500 for a code or a token already
  # issued; these requests prune nothing, so it cannot.
  describe "pruning" do
    test "an authorization, a code exchange and a renewal leave expired rows to the pruner",
         context do
      now = System.os_time(:second)
      expired_code = "expired-code-#{System.unique_integer([:positive])}"
      expired_token = "expired-token-#{System.unique_integer([:positive])}"
      expired_jti = "expired-jti-#{System.unique_integer([:positive])}"

      Repo.insert_all(ClientAssertion, [
        %{client_id: context.own, jti: expired_jti, expires_at: now - 3600}
      ])

      Repo.insert!(%Code{code_hash: Secret.hash(expired_code), expires_at: now - 3600})

      Repo.insert!(%RefreshToken{
        token_hash: Secret.hash(expired_token),
        family_id: Ecto.UUID.generate(),
        generation: 0,
        data: %{},
        expires_at: now - SignIn.absolute_limit_seconds() - 3600
      })

      body = signed_in(context)
      assert context |> refresh(body["refresh_token"]) |> json_response(200)

      assert Repo.get(Code, Secret.hash(expired_code))
      assert Repo.get(RefreshToken, Secret.hash(expired_token))
      assert Repo.exists?(from a in ClientAssertion, where: a.jti == ^expired_jti)
    end
  end

  ## Userinfo

  describe "userinfo" do
    test "names the holder of a sign-in's credential, by header or by form", context do
      body = signed_in(context)
      expected = %{"sub" => context.grace.id}

      bearer = build_conn() |> put_req_header("authorization", "bearer " <> body["access_token"])
      assert bearer |> get("/oauth/userinfo") |> json_response(200) == expected
      assert bearer |> post("/oauth/userinfo") |> json_response(200) == expected

      assert build_conn()
             |> form("/oauth/userinfo", %{"access_token" => body["access_token"]})
             |> json_response(200) ==
               expected
    end

    @tag evidence: "D-80"
    test "answers email and name for the scopes granted, read now, and nothing for openid alone",
         context do
      {:ok, _} = Accounts.rename_person(Scope.for_person(context.grace), context.grace, "Grace")

      scoped = fn scope ->
        context |> exchange(code(context, nil, %{"scope" => scope})) |> json_response(200)
      end

      userinfo = fn body ->
        build_conn()
        |> put_req_header("authorization", "Bearer " <> body["access_token"])
        |> get("/oauth/userinfo")
        |> json_response(200)
      end

      openid = scoped.("openid")
      assert openid["scope"] == "openid"
      assert userinfo.(openid) == %{"sub" => context.grace.id}

      # An unknown scope is ignored, and the order is EHOS's.
      all = scoped.("profile phone openid email")
      assert all["scope"] == "openid email profile"

      assert userinfo.(all) == %{
               "sub" => context.grace.id,
               "email" => context.grace.email,
               "email_verified" => true,
               "name" => "Grace"
             }

      {:ok, id_claims} = Joken.peek_claims(all["id_token"])

      assert {id_claims["email"], id_claims["email_verified"], id_claims["name"]} ==
               {context.grace.email, true, "Grace"}

      {:ok, openid_claims} = Joken.peek_claims(openid["id_token"])
      refute Enum.any?(~w(email email_verified name), &Map.has_key?(openid_claims, &1))

      # The credential carries the scopes, and nothing of who the person is.
      {:ok, access} = Joken.peek_claims(all["access_token"])
      assert access["scope"] == "openid email profile"
      refute Enum.any?(~w(email email_verified name), &Map.has_key?(access, &1))

      # Read now: a name changed since is the one answered, at userinfo and on renewal.
      {:ok, _} =
        Accounts.rename_person(Scope.for_person(context.grace), context.grace, "Grace H.")

      assert userinfo.(all)["name"] == "Grace H."
      renewed = context |> refresh(all["refresh_token"]) |> json_response(200)
      assert renewed["scope"] == "openid email profile"
      {:ok, renewed_claims} = Joken.peek_claims(renewed["id_token"])
      assert renewed_claims["name"] == "Grace H."
    end

    @tag evidence: "D-80"
    test "a renewal may ask for fewer of the sign-in's scopes, never another, and keeps the grant",
         context do
      all =
        context
        |> exchange(code(context, nil, %{"scope" => "openid email profile"}))
        |> json_response(200)

      # Asking beyond the grant, or without openid, is refused, and the refresh token stays usable.
      for scope <- ["openid phone", "email", "openid email address"] do
        assert context
               |> refresh(all["refresh_token"], %{"scope" => scope})
               |> json_response(400) == %{
                 "error" => "invalid_scope",
                 "error_description" => "a renewal asks for openid and none beyond the sign-in's"
               }
      end

      narrow =
        context |> refresh(all["refresh_token"], %{"scope" => "openid"}) |> json_response(200)

      assert narrow["scope"] == "openid"
      {:ok, claims} = Joken.peek_claims(narrow["id_token"])
      refute Map.has_key?(claims, "email")

      # The grant is kept: a later renewal asking nothing gets every scope again.
      again = context |> refresh(narrow["refresh_token"]) |> json_response(200)
      assert again["scope"] == "openid email profile"

      scopes =
        Repo.all(
          from e in Event,
            where: e.action == "credential.issue" and e.outcome == :allowed,
            order_by: e.occurred_at,
            select: e.details["scope"]
        )

      assert scopes == ["openid email profile", "openid", "openid email profile"]
    end

    @tag evidence: "D-80"
    test "refuses a credential for an application other than the client's own", context do
      bind_role(
        context.grace,
        context.other_role,
        {:application, context.other_application, context.production.id}
      )

      code = code(context, nil, %{"resource" => context.other_address, "scope" => "openid email"})

      body =
        context |> exchange(code, %{"resource" => context.other_address}) |> json_response(200)

      {:ok, %{"aud" => audience}} = Joken.peek_claims(body["access_token"])
      assert audience == context.other

      conn =
        build_conn()
        |> put_req_header("authorization", "Bearer " <> body["access_token"])
        |> get("/oauth/userinfo")

      assert json_response(conn, 401) == %{"error" => "invalid_token"}
    end

    @tag evidence: "D-80"
    test "refuses the credential of a person disabled since", context do
      body = signed_in(context)
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")
      {:ok, _} = Accounts.disable_person(Scope.for_person(administrator), context.grace)

      conn =
        build_conn()
        |> put_req_header("authorization", "Bearer " <> body["access_token"])
        |> get("/oauth/userinfo")

      assert json_response(conn, 401) == %{"error" => "invalid_token"}
    end

    test "refuses an ID token, a credential copied from the console, and nothing at all",
         context do
      body = signed_in(context)

      {:ok, copied} =
        Credentials.issue(
          Scope.for_person(context.grace),
          {:application, context.own_application, context.production.id}
        )

      for token <- [body["id_token"], copied.token, "garbage"] do
        conn =
          build_conn()
          |> put_req_header("authorization", "Bearer " <> token)
          |> get("/oauth/userinfo")

        assert json_response(conn, 401) == %{"error" => "invalid_token"}
        assert get_resp_header(conn, "www-authenticate") == [~s(Bearer error="invalid_token")]
      end

      conn = get(build_conn(), "/oauth/userinfo")
      assert json_response(conn, 401) == %{}
      assert get_resp_header(conn, "www-authenticate") == ["Bearer"]

      # Not by two methods at once (RFC 6750 §2).
      conn =
        build_conn()
        |> put_req_header("authorization", "Bearer " <> body["access_token"])
        |> form("/oauth/userinfo", %{"access_token" => body["access_token"]})

      assert json_response(conn, 400) == %{
               "error" => "invalid_request",
               "error_description" => "the token is sent one way"
             }

      assert get_resp_header(conn, "www-authenticate") == [~s(Bearer error="invalid_request")]

      # Not from the URL.
      assert json_response(
               post(build_conn(), "/oauth/userinfo?access_token=" <> body["access_token"]),
               401
             )
    end

    # #124: the parser keeps a repeated key's last value; the body is read as it was sent.
    test "refuses a token sent twice in the form, and reads none from another body", context do
      body = signed_in(context)
      token = body["access_token"]

      refused = fn conn, description ->
        assert json_response(conn, 400) == %{
                 "error" => "invalid_request",
                 "error_description" => description
               }

        assert get_resp_header(conn, "www-authenticate") == [~s(Bearer error="invalid_request")]
      end

      sent = fn conn, path, body ->
        conn
        |> put_req_header("content-type", "application/x-www-form-urlencoded")
        |> post(path, body)
      end

      for conn <- [
            build_conn(),
            put_req_header(build_conn(), "authorization", "Bearer " <> token)
          ],
          path <- ["/oauth/userinfo", "/oauth/%75serinfo"] do
        refused.(
          sent.(conn, path, "access_token=#{token}&access_token=another"),
          "the token is sent once"
        )
      end

      # Read otherwise by the parser, which takes `access_token[]` as the same parameter.
      refused.(
        sent.(build_conn(), "/oauth/userinfo", "access_token=#{token}&access_token[]=another"),
        "no parameter has brackets in its name"
      )

      # The parser reads the first of several content types.
      several = %{
        build_conn()
        | req_headers: [
            {"content-type", "application/x-www-form-urlencoded"},
            {"content-type", "text/plain"}
          ]
      }

      refused.(
        post(several, "/oauth/userinfo", "access_token=#{token}"),
        "one content type is sent"
      )

      refused.(
        sent.(several, "/oauth/userinfo", "access_token=#{token}"),
        "one content type is sent"
      )

      # RFC 6750 §2.2: in a form only. A JSON body's token is not read: no token at all.
      conn =
        build_conn()
        |> put_req_header("content-type", "application/json")
        |> post("/oauth/userinfo", Jason.encode!(%{"access_token" => body["access_token"]}))

      assert json_response(conn, 401) == %{}
      assert get_resp_header(conn, "www-authenticate") == ["Bearer"]

      # Nor a multipart body's.
      conn = post(build_conn(), "/oauth/userinfo", %{"access_token" => token, "file" => upload()})
      assert json_response(conn, 401) == %{}
    end

    # #168: refused before the router, still in OAuth's JSON (RFC 6750 §3.1).
    test "a body too large, undecodable or unstorable is invalid_request, uncached", context do
      token = signed_in(context)["access_token"]
      padding = String.duplicate("p", TokenBody.max_bytes())

      for {method, path, type, body, status} <- [
            {:post, "/oauth/userinfo", "application/x-www-form-urlencoded",
             "access_token=#{token}&padding=#{padding}", 413},
            {:post, "/oauth/%75serinfo", "application/json",
             Jason.encode!(%{"padding" => padding}), 413},
            {:post, "/oauth/userinfo", "application/json", "{", 400},
            {:post, "/oauth/userinfo", "application/x-www-form-urlencoded", "access_token=%00",
             400},
            {:get, "/oauth/userinfo?x=%00", nil, nil, 400}
          ] do
        conn = put_req_header(build_conn(), "accept", "text/html")
        conn = if type, do: put_req_header(conn, "content-type", type), else: conn
        conn = dispatch(conn, @endpoint, method, path, body)

        assert %{"error" => "invalid_request", "error_description" => _} =
                 json_response(conn, status)

        assert get_resp_header(conn, "cache-control") == ["no-store"]
        assert get_resp_header(conn, "www-authenticate") == [~s(Bearer error="invalid_request")]
      end
    end
  end

  defp upload,
    do: %Plug.Upload{path: __ENV__.file, filename: "x.txt", content_type: "text/plain"}

  ## Discovery

  describe "discovery" do
    test "says what EHOS serves, and nothing it does not", %{conn: conn} do
      document = conn |> get("/.well-known/openid-configuration") |> json_response(200)
      issuer = Credentials.issuer()

      assert document["issuer"] == issuer
      assert document["authorization_endpoint"] == issuer <> "/oauth/authorize"
      assert document["token_endpoint"] == issuer <> "/oauth/token"
      assert document["userinfo_endpoint"] == issuer <> "/oauth/userinfo"
      assert document["response_types_supported"] == ["code"]

      # D-110: and GitHub Actions' token exchanged for a deployment identity's credential.
      assert document["grant_types_supported"] ==
               [
                 "authorization_code",
                 "refresh_token",
                 "client_credentials",
                 "urn:ietf:params:oauth:grant-type:token-exchange"
               ]

      assert document["id_token_signing_alg_values_supported"] == ["Ed25519"]
      # D-89, D-110: `none` is the terminal's, and the token exchange's, whose proof is its token.
      assert document["token_endpoint_auth_methods_supported"] == ["private_key_jwt", "none"]
      assert document["code_challenge_methods_supported"] == ["S256"]
      assert document["scopes_supported"] == ["openid", "email", "profile"]
      assert ~w(email email_verified name) -- document["claims_supported"] == []
      assert document["authorization_response_iss_parameter_supported"] == true

      assert document["end_session_endpoint"] == issuer <> "/oauth/end_session"
      assert document["revocation_endpoint"] == issuer <> "/oauth/revoke"

      for absent <-
            ~w(registration_endpoint pushed_authorization_request_endpoint
                       introspection_endpoint device_authorization_endpoint
                       dpop_signing_alg_values_supported) do
        refute Map.has_key?(document, absent), absent
      end
    end

    test "names the issuer and the keys exactly as /.well-known/ehos-issuer does", %{conn: conn} do
      discovery = conn |> get("/.well-known/openid-configuration") |> json_response(200)
      issuer = build_conn() |> get("/.well-known/ehos-issuer") |> json_response(200)

      assert Map.take(discovery, ["issuer", "jwks_uri"]) ==
               Map.take(issuer, ["issuer", "jwks_uri"])
    end
  end

  # The clients of sign-in are exactly `clients`, by client_id.
  defp mock_fetch(clients), do: stub(ClientsMock, :fetch, &Map.fetch(clients, &1))

  defp mock_now(now), do: stub(Ehos.ClockMock, :utc_now, fn -> now end)
end
