defmodule EhosWeb.JWKSControllerTest do
  # A rotation replaces the node's key set, which every other test signs with.
  use EhosWeb.ConnCase, async: false

  alias Ehos.Credentials.Keys

  @moduletag evidence: "D-33"

  setup do
    keys = Keys.get()
    on_exit(fn -> :ok = Keys.put(keys) end)
    %{keys: keys}
  end

  test "publishes the public key EHOS signs with, to anyone, uncached", %{conn: conn, keys: keys} do
    conn = get(conn, "/.well-known/jwks.json")

    assert %{"keys" => [key]} = json_response(conn, 200)
    assert key["kid"] == keys.current.kid
    refute Map.has_key?(key, "d")
    assert get_resp_header(conn, "cache-control") == ["no-cache"]
  end

  test "publishes both keys during a rotation, the current one first", %{conn: conn} do
    previous = Keys.generate().current
    current = Keys.generate().current
    :ok = Keys.put(%Keys{current: current, all: [current, previous]})

    assert %{"keys" => keys} = conn |> get("/.well-known/jwks.json") |> json_response(200)
    assert Enum.map(keys, & &1["kid"]) == [current.kid, previous.kid]
  end
end
