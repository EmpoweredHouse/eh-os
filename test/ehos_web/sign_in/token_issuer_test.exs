defmodule EhosWeb.SignIn.TokenIssuerTest do
  # It configures the node's issuer, which every async test reads: not async.
  use EhosWeb.ConnCase, async: false

  alias Ehos.Credentials

  @moduletag evidence: "D-64"

  test "with an issuer that is not https, the token endpoint refuses before it reads anything" do
    config = Application.fetch_env!(:ehos, Credentials)
    on_exit(fn -> Application.put_env(:ehos, Credentials, config) end)
    Application.put_env(:ehos, Credentials, Keyword.put(config, :issuer, "http://localhost:4000"))

    conn =
      build_conn()
      |> put_req_header("content-type", "application/x-www-form-urlencoded")
      |> post("/oauth/token", "grant_type=authorization_code&code=c")

    assert %{"error" => "invalid_request", "error_description" => description} =
             json_response(conn, 400)

    assert description =~ "https"
  end
end
