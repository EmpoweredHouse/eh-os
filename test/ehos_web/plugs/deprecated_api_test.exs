defmodule EhosWeb.Plugs.DeprecatedAPITest do
  # Sets the global log level, which the suite keeps at warnings.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Ehos.Accounts.Scope
  alias EhosWeb.Plugs.DeprecatedAPI

  @moduletag evidence: "D-91"

  setup do
    level = Logger.level()
    Logger.configure(level: :info)
    on_exit(fn -> Logger.configure(level: level) end)
  end

  defp call(path, scope) do
    :get
    |> Plug.Test.conn(path)
    |> Plug.Conn.assign(:current_scope, scope)
    |> DeprecatedAPI.call([])
  end

  test "marks a call at an old path, and logs who made it and the path that replaces it" do
    scope = %Scope{person: %{id: "p-1"}, via: :api}

    log =
      capture_log(fn ->
        assert call("/api/me/roles", scope) |> Plug.Conn.get_resp_header("deprecation") ==
                 ["@1791676800"]
      end)

    assert log =~ "called by person p-1: GET /api/me/roles; use /api/v1/me/roles"
  end

  test "names a workload as the caller" do
    assert capture_log(fn -> call("/api/people", %Scope{workload: %{id: "w-1"}, via: :api}) end) =~
             "called by workload w-1: GET /api/people"
  end

  test "leaves a call at /api/v1 alone" do
    log =
      capture_log(fn ->
        assert call("/api/v1/me/roles", %Scope{person: %{id: "p-1"}})
               |> Plug.Conn.get_resp_header("deprecation") == []
      end)

    assert log == ""
  end
end
