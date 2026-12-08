defmodule EhosWeb.SignIn.AssistantKeyTest do
  # D-219: a listed assistant's client whose document names `private_key_jwt` proves itself at the
  # token endpoint with a key from the `jwks_uri` on its document's host, as ChatGPT's does.
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AssistantClientsFixtures
  import Ehos.AuthorityFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Credentials
  alias Ehos.Repo
  alias Ehos.SignIn
  alias Ehos.SignIn.{Client, ClientDocumentMock, ClientsMock, SettingsMock}

  @moduletag evidence: "D-219"

  @verifier String.duplicate("k", 43)
  # D-215: an ephemeral environment of this name, which the sign-ins consent for. This module's
  # tests run one at a time, and no other module names it.
  @environment "assistant-key"
  @mcp "https://mcp.ehos.test/assistant-key"
  @redirect "https://chatgpt.com/connector_platform_oauth_redirect"
  @kid "cimd-20260428030119"
  @assertion_type "urn:ietf:params:oauth:client-assertion-type:jwt-bearer"
  @refused %{"error" => "invalid_client", "error_description" => "client authentication failed"}
  @key_required %{
    "error" => "invalid_client",
    "error_description" => "private_key_jwt is required"
  }

  setup_all do
    # RSA keys are slow to make: one of ChatGPT's size, and one too small, for every test.
    %{
      rsa: JOSE.JWK.generate_key({:rsa, 2048}),
      small_rsa: JOSE.JWK.generate_key({:rsa, 1024})
    }
  end

  setup do
    stub(SettingsMock, :mcp_inspector?, fn -> false end)
    stub(SettingsMock, :assistant_client_hosts, fn -> ["chatgpt.com", "elsewhere.example"] end)

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    environment = environment_fixture(%{name: @environment})
    version = submit_manifest!(administrator)
    {:ok, _} = put_in_force(admin, version, environment)

    grace = person_fixture()
    bind_role(grace, "office.accountant", {:application, version.application_id, environment.id})

    %{grace: grace}
  end

  describe "a client whose document names private_key_jwt, shaped as ChatGPT's" do
    test "gets an assistant token with a valid RS256 assertion, and renews it with another",
         %{grace: grace, rsa: rsa} do
      url = chatgpt(rsa)
      code = code(grace, url)

      assert %{"access_token" => access_token, "refresh_token" => refresh_token} =
               exchange(code, url, assertion(rsa, url, "RS256")) |> json_response(200)

      {:ok, claims} = Joken.peek_claims(access_token)
      assert {claims["client_id"], claims["aud"]} == {url, @mcp}
      assert claims["scope"] == "ehos.mcp.read ehos.mcp.write"

      assert %{"access_token" => _renewed, "refresh_token" => _rotated} =
               refresh(url, refresh_token, assertion(rsa, url, "RS256")) |> json_response(200)
    end

    test "fetches its keys from the jwks_uri its document names, through the egress proxy",
         %{grace: grace, rsa: rsa} do
      stub(SettingsMock, :egress_proxy, fn -> "egress.ehos:3128" end)
      url = chatgpt(rsa)
      test = self()

      stub(ClientDocumentMock, :fetch, fn fetched, opts ->
        send(test, {:fetched, fetched, opts[:connect_options][:proxy]})
        documents(url, rsa).(fetched, opts)
      end)

      assert %{"access_token" => _token} =
               grace
               |> code(url)
               |> exchange(url, assertion(rsa, url, "RS256"))
               |> json_response(200)

      assert_received {:fetched, ^url, {:http, "egress.ehos", 3128, _options}}

      assert_received {:fetched, "https://chatgpt.com/oauth/jwks.json",
                       {:http, "egress.ehos", 3128, _options}}
    end

    test "is refused with no assertion, at the code exchange and at a renewal",
         %{grace: grace, rsa: rsa} do
      url = chatgpt(rsa)
      code = code(grace, url)

      assert exchange(code, url, nil) |> json_response(401) == @key_required

      %{"refresh_token" => refresh_token} =
        exchange(code, url, assertion(rsa, url, "RS256")) |> json_response(200)

      assert refresh(url, refresh_token, nil) |> json_response(401) == @key_required
    end

    test "is refused when it presents an assertion again", %{grace: grace, rsa: rsa} do
      url = chatgpt(rsa)
      assertion = assertion(rsa, url, "RS256")

      %{"refresh_token" => refresh_token} =
        grace |> code(url) |> exchange(url, assertion) |> json_response(200)

      assert refresh(url, refresh_token, assertion) |> json_response(401) == @refused
    end

    test "is refused for an algorithm other than its key's, whatever the assertion says",
         %{grace: grace, rsa: rsa} do
      for keys <- [jwks(rsa), jwks(rsa, without: "alg")],
          alg <- ["PS256", "RS384", "RS512", "HS256", "none"] do
        url = chatgpt(rsa, keys)
        conn = grace |> code(url) |> exchange(url, assertion(rsa, url, alg))
        assert json_response(conn, 401) == @refused, alg
      end
    end

    test "ends its own sign-in without an assertion, as the revocation endpoint asks none",
         %{grace: grace, rsa: rsa} do
      url = chatgpt(rsa)

      %{"refresh_token" => refresh_token} =
        grace |> code(url) |> exchange(url, assertion(rsa, url, "RS256")) |> json_response(200)

      %{"refresh_token" => other_sign_in} =
        grace |> code(url) |> exchange(url, assertion(rsa, url, "RS256")) |> json_response(200)

      # An assertion it sends is checked: one from another key revokes nothing.
      other = JOSE.JWK.generate_key({:rsa, 2048})
      bad = Map.merge(%{"token" => refresh_token}, client_auth(assertion(other, url, "RS256")))
      assert revoke(url, bad) |> json_response(401) == @refused

      %{"refresh_token" => refresh_token} =
        refresh(url, refresh_token, assertion(rsa, url, "RS256")) |> json_response(200)

      assert response(revoke(url, %{"token" => refresh_token}), 200)

      assert %{"error" => "invalid_grant"} =
               refresh(url, refresh_token, assertion(rsa, url, "RS256")) |> json_response(400)

      assert [%Event{outcome: :allowed, details: %{"client_id" => ^url, "how" => "logout"}}] =
               Repo.all(from e in Event, where: e.action == "sign_in.revoke")

      # Only the family of the token it presents ends.
      assert %{"refresh_token" => _rotated} =
               refresh(url, other_sign_in, assertion(rsa, url, "RS256")) |> json_response(200)
    end

    test "is refused for an assertion signed by another key", %{grace: grace, rsa: rsa} do
      url = chatgpt(rsa)
      other = JOSE.JWK.generate_key({:rsa, 2048})
      conn = grace |> code(url) |> exchange(url, assertion(other, url, "RS256"))
      assert json_response(conn, 401) == @refused
    end

    test "keeps its used assertion when its URL is longer than 255 characters",
         %{grace: grace, rsa: rsa} do
      url = "https://chatgpt.com/" <> String.duplicate("c", 300) <> ".json"
      listed_client_fixture(url: url)
      stub(ClientDocumentMock, :fetch, documents(url, rsa))
      assertion = assertion(rsa, url, "RS256")

      %{"refresh_token" => refresh_token} =
        grace |> code(url) |> exchange(url, assertion) |> json_response(200)

      assert refresh(url, refresh_token, assertion) |> json_response(401) == @refused
    end

    test "keeps requiring a key for a sign-in made with one after its document turns public",
         %{grace: grace, rsa: rsa} do
      url = unique_url("chatgpt.com")
      listed_client_fixture(url: url)
      # Kept 1 ms, so each request reads the document as it is now.
      stub(ClientDocumentMock, :fetch, fn
        ^url, _opts -> {:ok, document(url), 1}
        "https://chatgpt.com/oauth/jwks.json", _opts -> {:ok, jwks(rsa), 1}
      end)

      %{"refresh_token" => refresh_token} =
        grace |> code(url) |> exchange(url, assertion(rsa, url, "RS256")) |> json_response(200)

      %{"refresh_token" => refresh_token} =
        refresh(url, refresh_token, assertion(rsa, url, "RS256")) |> json_response(200)

      public = url |> document() |> Map.put("token_endpoint_auth_method", "none")
      stub(ClientDocumentMock, :fetch, fn ^url, _opts -> {:ok, public, 1} end)
      Process.sleep(2)

      assert refresh(url, refresh_token, nil) |> json_response(400) == %{
               "error" => "invalid_grant",
               "error_description" => "the sign-in was made with a key"
             }

      # A sign-in made while it is public needs none.
      %{"refresh_token" => public_token} =
        grace |> code(url) |> exchange(url, nil) |> json_response(200)

      assert %{"refresh_token" => _rotated} =
               refresh(url, public_token, nil) |> json_response(200)
    end

    test "keeps the keys it can verify from a set that also holds others",
         %{grace: grace, rsa: rsa, small_rsa: small_rsa} do
      old = small_rsa |> public() |> Map.merge(%{"kid" => "old", "alg" => "RS256"})
      %{"keys" => [current]} = jwks(rsa)
      encryption = rsa |> public() |> Map.merge(%{"kid" => "enc", "use" => "enc"})
      url = chatgpt(rsa, %{"keys" => [old, encryption, current]})

      assert %{"access_token" => _token} =
               grace
               |> code(url)
               |> exchange(url, assertion(rsa, url, "RS256"))
               |> json_response(200)
    end

    test "keeps a good key from a set that also holds a key attesto finds malformed",
         %{grace: grace, rsa: rsa} do
      %{"keys" => [current]} = jwks(rsa)
      malformed = current |> Map.delete("e") |> Map.put("kid", "malformed")
      url = chatgpt(rsa, %{"keys" => [malformed, current]})

      assert %{"access_token" => _token} =
               grace
               |> code(url)
               |> exchange(url, assertion(rsa, url, "RS256"))
               |> json_response(200)
    end

    test "may sign with an Ed25519 key, whose alg is none, Ed25519 or EdDSA", %{grace: grace} do
      ed25519 = JOSE.JWK.generate_key({:okp, :Ed25519})

      for keys <- [
            jwks(ed25519),
            malformed(ed25519, &Map.put(&1, "alg", "Ed25519")),
            malformed(ed25519, &Map.put(&1, "alg", "EdDSA"))
          ] do
        url = chatgpt(ed25519, keys)

        assert %{"access_token" => _token} =
                 grace
                 |> code(url)
                 |> exchange(url, assertion(ed25519, url, "Ed25519"))
                 |> json_response(200),
               inspect(keys)
      end
    end
  end

  describe "a document whose keys EHOS does not take" do
    test "refuses the sign-in: a jwks_uri on another host, port or scheme, or keys in the document",
         %{grace: grace, rsa: rsa} do
      for document <- [
            &Map.put(&1, "jwks_uri", "https://elsewhere.example/oauth/jwks.json"),
            &Map.put(&1, "jwks_uri", "https://chatgpt.com:8443/oauth/jwks.json"),
            &Map.put(&1, "jwks_uri", "http://chatgpt.com/oauth/jwks.json"),
            &(&1 |> Map.delete("jwks_uri") |> Map.put("jwks", jwks(rsa)))
          ] do
        url = unique_url("chatgpt.com")
        listed_client_fixture(url: url)
        mock_documents(%{url => document.(document(url))})

        conn = authorize(build_conn() |> signed_in_for(grace, url), url)
        assert html_response(conn, 400) =~ "EHOS does not know the application"
      end
    end

    test "refuses the sign-in: keys that cannot be fetched, hold a private or symmetric key, or no key for signing with RS256 over 2048 bits or Ed25519",
         %{grace: grace, rsa: rsa, small_rsa: small_rsa} do
      jwks_uri = "https://chatgpt.com/oauth/jwks.json"
      {_modules, private} = JOSE.JWK.to_map(rsa)
      ec = JOSE.JWK.generate_key({:ec, "P-256"})
      ed25519 = JOSE.JWK.generate_key({:okp, :Ed25519})
      ed448 = JOSE.JWK.generate_key({:okp, :Ed448})

      for keys <- [
            {:error, :unreachable},
            {:ok, %{}, 60_000},
            {:ok, %{"keys" => []}, 60_000},
            {:ok, jwks(small_rsa), 60_000},
            {:ok, jwks(ec), 60_000},
            # Keys EHOS would skip at the token request: one that names PS256, one for
            # encryption, one whose operations do not include verify.
            {:ok, jwks(rsa, alg: "PS256"), 60_000},
            {:ok, %{"keys" => [Map.put(jwks(rsa)["keys"] |> hd(), "use", "enc")]}, 60_000},
            {:ok, %{"keys" => [Map.put(jwks(rsa)["keys"] |> hd(), "key_ops", ["sign"])]}, 60_000},
            {:ok, %{"keys" => [private]}, 60_000},
            # Keys attesto finds malformed at the token request: an RSA key with no exponent, an
            # even one or one above 65537, an Ed25519 key whose point is not canonical, an `alg`
            # that contradicts the key's type.
            {:ok, malformed(rsa, &Map.delete(&1, "e")), 60_000},
            {:ok, malformed(rsa, &Map.put(&1, "e", "Ag")), 60_000},
            {:ok, malformed(rsa, &Map.put(&1, "e", "AQAAAQ")), 60_000},
            {:ok, malformed(ed25519, &Map.put(&1, "x", non_canonical_point())), 60_000},
            {:ok, malformed(ed25519, &Map.put(&1, "alg", "RS256")), 60_000},
            # An Ed448 key, which attesto verifies under EdDSA, and EHOS does not keep.
            {:ok, jwks(ed448), 60_000},
            {:ok, malformed(ed448, &Map.put(&1, "alg", "EdDSA")), 60_000},
            {:ok, %{"keys" => [public(rsa), %{"kty" => "oct", "k" => "c2VjcmV0"}]}, 60_000}
          ] do
        url = unique_url("chatgpt.com")
        listed_client_fixture(url: url)

        stub(ClientDocumentMock, :fetch, fn
          ^url, _opts -> {:ok, document(url), :timer.hours(1)}
          ^jwks_uri, _opts -> keys
        end)

        conn = authorize(build_conn() |> signed_in_for(grace, url), url)
        assert html_response(conn, 400) =~ "EHOS does not know the application"
      end
    end
  end

  test "a workload's RS256 assertion is still refused, its Ed25519 one accepted", %{rsa: rsa} do
    ed25519 = JOSE.JWK.generate_key({:okp, :Ed25519})
    client_id = "ledger#{System.unique_integer([:positive])}/#{@environment}"

    workload = %Client{
      client_id: client_id,
      redirect_uri: "https://ledger.example/auth/ehos/callback",
      post_logout_redirect_uri: nil,
      jwks: %{
        "keys" => [
          Map.put(public(rsa), "alg", "RS256"),
          Map.put(public(ed25519), "alg", "Ed25519")
        ]
      },
      own: client_id,
      resources: %{}
    }

    stub(ClientsMock, :fetch, fn ^client_id -> {:ok, workload} end)
    code = %{"grant_type" => "authorization_code", "code" => "no-such-code"}

    assert token(Map.merge(code, client_auth(assertion(rsa, client_id, "RS256", nil))))
           |> json_response(401) == @refused

    assert %{"error" => "invalid_grant"} =
             token(Map.merge(code, client_auth(assertion(ed25519, client_id, "Ed25519", nil))))
             |> json_response(400)
  end

  test "discovery names RS256 beside Ed25519 for assertions" do
    assert SignIn.discovery()["token_endpoint_auth_signing_alg_values_supported"] ==
             ["Ed25519", "EdDSA", "RS256"]

    assert SignIn.discovery()["token_endpoint_auth_methods_supported"] == [
             "private_key_jwt",
             "none"
           ]
  end

  ## Helpers

  # A listed URL on chatgpt.com whose document is ChatGPT's, with `keys` at its jwks_uri.
  defp chatgpt(key, keys \\ nil) do
    url = unique_url("chatgpt.com")
    listed_client_fixture(url: url)
    stub(ClientDocumentMock, :fetch, documents(url, key, keys))
    url
  end

  defp documents(url, key, keys \\ nil) do
    keys = keys || jwks(key)

    fn
      ^url, _opts -> {:ok, document(url), :timer.hours(1)}
      "https://chatgpt.com/oauth/jwks.json", _opts -> {:ok, keys, :timer.minutes(5)}
    end
  end

  defp mock_documents(documents),
    do:
      stub(ClientDocumentMock, :fetch, fn url, _opts ->
        {:ok, Map.fetch!(documents, url), 60_000}
      end)

  # As https://chatgpt.com/oauth/client.json read on 7 December 2026, at another URL.
  defp document(url) do
    %{
      "client_id" => url,
      "client_uri" => "https://chatgpt.com/",
      "redirect_uris" => [@redirect],
      "token_endpoint_auth_method" => "private_key_jwt",
      "token_endpoint_auth_methods_supported" => ["none", "private_key_jwt"],
      "grant_types" => [
        "authorization_code",
        "refresh_token",
        "urn:ietf:params:oauth:grant-type:jwt-bearer"
      ],
      "response_types" => ["code"],
      "client_name" => "ChatGPT",
      "token_endpoint_auth_signing_alg" => "RS256",
      "jwks_uri" => "https://chatgpt.com/oauth/jwks.json"
    }
  end

  # The key set as ChatGPT's: one key, its `kid`, `use` and, for RSA, `alg` RS256 unless `opts`
  # name another or none.
  defp jwks(key, opts \\ []) do
    public = public(key) |> Map.merge(%{"kid" => @kid, "use" => "sig"})

    public =
      if public["kty"] == "RSA", do: Map.put(public, "alg", opts[:alg] || "RS256"), else: public

    %{"keys" => [Map.drop(public, List.wrap(opts[:without]))]}
  end

  # The key set of `key`, its one key changed by `change`: made malformed, or given another `alg`.
  defp malformed(key, change),
    do: %{"keys" => [key |> jwks() |> Map.fetch!("keys") |> hd() |> change.()]}

  # An Ed25519 point whose y is 2^255 - 1, at or above the field's prime: no canonical encoding.
  defp non_canonical_point,
    do: Base.url_encode64(:binary.copy(<<255>>, 31) <> <<127>>, padding: false)

  defp public(key) do
    {_modules, public} = key |> JOSE.JWK.to_public() |> JOSE.JWK.to_map()
    public
  end

  # Signed by `key` with `alg` in its header, naming `kid` there unless it is nil.
  defp assertion(key, client_id, alg, kid \\ @kid) do
    now = Ehos.Clock.unix_now()

    claims = %{
      "iss" => client_id,
      "sub" => client_id,
      "aud" => Credentials.issuer() <> "/oauth/token",
      "jti" => Ecto.UUID.generate(),
      "iat" => now,
      "exp" => now + 60
    }

    header = if kid, do: %{"alg" => alg, "kid" => kid}, else: %{"alg" => alg}
    signed(key, header, claims)
  end

  # HS256 keyed with the public key's modulus, the confusion an RSA verifier must refuse.
  defp signed(key, %{"alg" => "HS256"} = header, claims) do
    {:ok, modulus} = key |> public() |> Map.fetch!("n") |> Base.url_decode64(padding: false)
    compact(header, claims, &:crypto.mac(:hmac, :sha256, modulus, &1))
  end

  defp signed(_key, %{"alg" => "none"} = header, claims),
    do: compact(header, claims, fn _input -> "" end)

  defp signed(key, header, claims) do
    {_modules, assertion} = key |> JOSE.JWT.sign(header, claims) |> JOSE.JWS.compact()
    assertion
  end

  defp compact(header, claims, sign) do
    input = encode(Jason.encode!(header)) <> "." <> encode(Jason.encode!(claims))
    input <> "." <> encode(sign.(input))
  end

  defp encode(bytes), do: Base.url_encode64(bytes, padding: false)

  defp client_auth(nil), do: %{}

  defp client_auth(assertion),
    do: %{"client_assertion_type" => @assertion_type, "client_assertion" => assertion}

  defp request(client_id) do
    challenge = Base.url_encode64(:crypto.hash(:sha256, @verifier), padding: false)

    # What ChatGPT asks: the OpenID scopes EHOS advertises beside the MCP ones, and the resource.
    URI.encode_query(%{
      "response_type" => "code",
      "client_id" => client_id,
      "redirect_uri" => @redirect,
      "scope" => "openid email profile ehos.mcp.read ehos.mcp.write",
      "state" => "the-state",
      "code_challenge" => challenge,
      "code_challenge_method" => "S256",
      "resource" => @mcp
    })
  end

  defp authorize(conn, client_id), do: get(conn, "/oauth/authorize?" <> request(client_id))

  # A browser where `person` has just typed their password for this request.
  defp signed_in_for(conn, person, client_id) do
    conn
    |> log_in_person(person)
    |> put_session(:signed_in_for, %{
      "client_id" => client_id,
      "request" => EhosWeb.PersonAuth.request_digest(request(client_id)),
      "at" => System.os_time(:second),
      "at_us" => System.os_time(:microsecond)
    })
  end

  # The person's answer on the consent page, write, and the code it gives.
  defp code(person, client_id) do
    shown = build_conn() |> signed_in_for(person, client_id) |> authorize(client_id)
    %{"mark" => %{"request" => request}} = get_session(shown, :consent_for)

    answered =
      shown
      |> recycle()
      |> post("/oauth/authorize/consent", %{"answer" => "write", "request" => request})

    "/oauth/authorize/continue?" <> query = redirected_to(answered, 303)
    url = answered |> recycle() |> get("/oauth/authorize?" <> query) |> redirected_to(302)
    %{"code" => code} = url |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()
    code
  end

  defp token(params) do
    build_conn()
    |> put_req_header("content-type", "application/x-www-form-urlencoded")
    |> post("/oauth/token", URI.encode_query(params))
  end

  defp exchange(code, client_id, assertion) do
    %{
      "grant_type" => "authorization_code",
      "client_id" => client_id,
      "code" => code,
      "redirect_uri" => @redirect,
      "code_verifier" => @verifier,
      "resource" => @mcp
    }
    |> Map.merge(client_auth(assertion))
    |> token()
  end

  defp revoke(client_id, params) do
    build_conn()
    |> put_req_header("content-type", "application/x-www-form-urlencoded")
    |> post("/oauth/revoke", URI.encode_query(Map.put(params, "client_id", client_id)))
  end

  defp refresh(client_id, refresh_token, assertion) do
    %{
      "grant_type" => "refresh_token",
      "client_id" => client_id,
      "refresh_token" => refresh_token,
      "resource" => @mcp
    }
    |> Map.merge(client_auth(assertion))
    |> token()
  end
end
