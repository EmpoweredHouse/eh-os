defmodule EhosWeb.IssuerControllerTest do
  use EhosWeb.ConnCase, async: true

  import Ehos.AccountsFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Credentials

  @moduletag evidence: "D-44"

  test "publishes the issuer document, to anyone, uncached", %{conn: conn} do
    conn = get(conn, "/.well-known/ehos-issuer")

    assert json_response(conn, 200) == %{
             "schema" => "ehos.issuer/v1",
             "issuer" => Credentials.issuer(),
             "jwks_uri" => Credentials.issuer() <> "/.well-known/jwks.json",
             "credential_signing_alg" => "Ed25519",
             "credential_max_lifetime" => Credentials.max_lifetime_seconds()
           }

    assert get_resp_header(conn, "cache-control") == ["no-cache"]
  end

  test "names the issuer an issued credential names, and a maximum that covers its lifetime",
       %{conn: conn} do
    document = conn |> get("/.well-known/ehos-issuer") |> json_response(200)
    {:ok, issued} = Credentials.issue(Scope.for_person(person_fixture()), :ehos)
    {:ok, claims} = Joken.peek_claims(issued.token)

    assert claims["iss"] == document["issuer"]
    assert claims["exp"] - claims["iat"] <= document["credential_max_lifetime"]
  end

  test "names a jwks_uri, on the issuer's origin, that serves the keys", %{conn: conn} do
    document = conn |> get("/.well-known/ehos-issuer") |> json_response(200)
    jwks_uri = URI.parse(document["jwks_uri"])
    issuer = URI.parse(document["issuer"])

    assert {jwks_uri.scheme, jwks_uri.host, jwks_uri.port} ==
             {issuer.scheme, issuer.host, issuer.port}

    assert build_conn() |> get(jwks_uri.path) |> json_response(200) == Credentials.jwks()
  end
end
