defmodule EhosWeb.PageControllerTest do
  use EhosWeb.ConnCase, async: true

  test "GET / serves the EHOS home page", %{conn: conn} do
    conn = get(conn, ~p"/")

    assert html_response(conn, 200) =~ "Software your company owns"
  end
end
