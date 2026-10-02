defmodule EhosWeb.FormBodyReaderTest do
  # #124: the token endpoint's form body is kept as it was sent, and no other request's.
  use ExUnit.Case, async: true

  import Plug.Test

  alias EhosWeb.FormBodyReader

  @moduletag evidence: "D-64"

  test "keeps the token endpoint's body, read in parts, whole and in order" do
    body = "grant_type=refresh_token&resource=a&resource=b"
    conn = conn(:post, "/oauth/token", body)

    assert {:more, first, conn} = FormBodyReader.read_body(conn, length: 10, read_length: 10)
    assert {:ok, rest, conn} = FormBodyReader.read_body(conn, length: 1_000)

    assert first <> rest == body
    assert conn.private.ehos_form_body == body
  end

  test "keeps nothing of any other request's body" do
    conn = conn(:post, "/people/log-in", "person[email]=a%40example.com")

    assert {:ok, "person[email]=a%40example.com", conn} = FormBodyReader.read_body(conn, [])
    refute Map.has_key?(conn.private, :ehos_form_body)
  end
end
