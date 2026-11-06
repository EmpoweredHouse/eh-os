defmodule EhosWeb.SignIn.TokenIssuerTest do
  use EhosWeb.ConnCase, async: true

  @moduletag evidence: "D-64"

  test "with an issuer that is not https, the token endpoint refuses before it reads anything" do
    mock_issuer("http://localhost:4000")

    conn =
      build_conn()
      |> put_req_header("content-type", "application/x-www-form-urlencoded")
      |> post("/oauth/token", "grant_type=authorization_code&code=c")

    assert %{"error" => "invalid_request", "error_description" => description} =
             json_response(conn, 400)

    assert description =~ "https"
  end

  defp mock_issuer(issuer),
    do: Hammox.stub(Ehos.Credentials.SettingsMock, :issuer, fn -> issuer end)
end
