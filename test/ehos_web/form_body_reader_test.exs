defmodule EhosWeb.FormBodyReaderTest do
  # #124: the names a kept route's form body sends are kept, each as often as it is sent, and
  # nothing else: no value, no other request's body, no body that is not a form.
  use ExUnit.Case, async: true

  import Plug.Conn, only: [put_req_header: 3]
  import Plug.Test

  alias EhosWeb.FormBodyReader

  @moduletag evidence: "D-64"

  @paths [["oauth", "token"]]

  defp form(path, body),
    do:
      :post
      |> conn(path, body)
      |> put_req_header("content-type", "application/x-www-form-urlencoded; charset=utf-8")

  test "keeps the names a kept route's form body sends, in order and repeated, but no value" do
    body = "grant_type=refresh_token&resource=a&&resource=b&refresh_token=secret"

    assert {:ok, ^body, conn} =
             FormBodyReader.read_body(form("/oauth/token", body), [], @paths, 1_000)

    # The empty pair is dropped, as the parser drops it.
    assert conn.private.ehos_form_names == ~w(grant_type resource resource refresh_token)
    refute inspect(conn.private) =~ "secret"
  end

  test "an empty name is a name, with a value or without, as the parser has it" do
    assert {:ok, _body, conn} =
             FormBodyReader.read_body(form("/oauth/token", "=x&&="), [], @paths, 1_000)

    assert conn.private.ehos_form_names == ["", ""]
  end

  test "a form is the first content type sent, as the parser reads it" do
    conn = form("/oauth/token", "")

    assert FormBodyReader.form?(%{
             conn
             | req_headers: conn.req_headers ++ [{"content-type", "text/plain"}]
           })

    refute FormBodyReader.form?(%{
             conn
             | req_headers: [{"content-type", "text/plain"} | conn.req_headers]
           })
  end

  test "reads a kept route's body only up to its bound, whatever the parser allows" do
    body = String.duplicate("a", 2_000)

    assert {:more, _part, conn} =
             FormBodyReader.read_body(
               form("/oauth/token", body),
               [length: 1_000_000],
               @paths,
               1_000
             )

    refute Map.has_key?(conn.private, :ehos_form_names)
  end

  test "keeps nothing of another route's body, or of a body that is not a form" do
    login = form("/people/log-in", "person[email]=a%40example.com")
    assert {:ok, _body, conn} = FormBodyReader.read_body(login, [], @paths, 1_000)
    refute Map.has_key?(conn.private, :ehos_form_names)

    json =
      :post
      |> conn("/oauth/token", ~s({"grant_type": "refresh_token"}))
      |> put_req_header("content-type", "application/json")

    assert {:ok, _body, conn} = FormBodyReader.read_body(json, [], @paths, 1_000)
    refute Map.has_key?(conn.private, :ehos_form_names)
  end

  test "a form is application/x-www-form-urlencoded in any case, with any parameters" do
    assert FormBodyReader.form?(form("/oauth/token", ""))

    upper =
      :post
      |> conn("/oauth/token", "")
      |> put_req_header("content-type", "Application/X-WWW-Form-Urlencoded")

    assert FormBodyReader.form?(upper)

    other =
      :post
      |> conn("/oauth/token", "")
      |> put_req_header("content-type", "application/x-www-form-urlencodedx")

    refute FormBodyReader.form?(other)
  end
end
