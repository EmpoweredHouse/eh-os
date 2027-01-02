defmodule EhosWeb.SchemaControllerTest do
  use EhosWeb.ConnCase, async: true

  @moduletag evidence: "D-51"

  test "serves each version's schema to anyone, byte for byte as the release carries it", %{
    conn: conn
  } do
    conn = get(conn, "/schemas/ehos.yaml/v1.json")

    assert response(conn, 200) == File.read!("priv/schemas/ehos.yaml/v1.json")
    assert ["application/schema+json" <> _] = get_resp_header(conn, "content-type")
    assert get_resp_header(conn, "access-control-allow-origin") == ["*"]
  end

  test "answers 404 for a version EHOS does not accept, or a name that is not one", %{conn: conn} do
    for path <- ~w(/schemas/ehos.yaml/v10.json /schemas/ehos.yaml/v1 /schemas/ehos.yaml/x.json
                   /schemas/ehos.yaml/v1.json.json) do
      assert %{
               "errors" => %{
                 "detail" =>
                   "no such schema; EHOS accepts ehos.yaml/v1, ehos.yaml/v2, ehos.yaml/v3, " <>
                     "ehos.yaml/v4, ehos.yaml/v5, ehos.yaml/v6, ehos.yaml/v7, " <>
                     "ehos.yaml/v8, ehos.yaml/v9"
               }
             } =
               conn |> get(path) |> json_response(404)
    end
  end
end
