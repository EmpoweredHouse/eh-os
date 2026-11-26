defmodule Mix.Tasks.Ehos.Ehosctl.FetchTest do
  # Replaces the Mix shell, so it must not run beside tests that read it. The token comes from
  # Ehos.Dev.EnvironmentMock and GitHub's API is Req.Test's. What a download checks is covered by
  # Ehos.Dev.EhosctlTest; here, what the task sends and says.
  use ExUnit.Case, async: false

  import Hammox

  alias Ehos.Dev.EnvironmentMock
  alias Mix.Tasks.Ehos.Ehosctl.Fetch

  @moduletag :tmp_dir

  setup :verify_on_exit!

  setup do
    Mix.shell(Mix.Shell.Process)
    on_exit(fn -> Mix.shell(Mix.Shell.IO) end)
  end

  test "asks GitHub with the token EHOSCTL_RELEASE_TOKEN holds, and says what GitHub answered", %{
    tmp_dir: dir
  } do
    mock_github(404)
    mock_get(%{"EHOSCTL_RELEASE_TOKEN" => "a-token"})

    error = assert_raise Mix.Error, fn -> fetch(dir) end

    assert error.message =~ "was not found: GitHub answered 404"
    assert_received {:asked, ["Bearer a-token"]}
    refute_received {:mix_shell, :info, _path}
  end

  test "asks GitHub with no token when EHOSCTL_RELEASE_TOKEN is not set", %{tmp_dir: dir} do
    mock_github(429)
    mock_get(%{})

    error = assert_raise Mix.Error, fn -> fetch(dir) end

    assert error.message =~ "Set EHOSCTL_RELEASE_TOKEN to a GitHub token"
    assert_received {:asked, []}
  end

  defp fetch(dir) do
    Fetch.run(["--dir", dir],
      environment: EnvironmentMock,
      req_options: [plug: {Req.Test, __MODULE__}, retry: false]
    )
  end

  defp mock_github(status) do
    test = self()

    Req.Test.stub(__MODULE__, fn conn ->
      send(test, {:asked, Plug.Conn.get_req_header(conn, "authorization")})
      Plug.Conn.send_resp(conn, status, "")
    end)
  end

  defp mock_get(variables) do
    expect(EnvironmentMock, :get, fn "EHOSCTL_RELEASE_TOKEN" = name -> variables[name] end)
  end
end
