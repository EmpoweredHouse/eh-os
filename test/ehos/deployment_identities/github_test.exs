defmodule Ehos.DeploymentIdentities.GitHubTest do
  # D-222: the three questions EHOS asks GitHub when a person signs in with GitHub to link their
  # account, bounded: no redirect, no retry, 64 KiB, ten seconds, and an answer that names no valid
  # GitHub user is refused. Req.Test stands in for GitHub, given to each call as its `plug:`.
  use ExUnit.Case, async: true

  use Hammox.Protect,
    module: Ehos.DeploymentIdentities.GitHubImpl,
    behaviour: Ehos.DeploymentIdentities.GitHub

  import ExUnit.CaptureLog

  alias Ehos.DeploymentIdentities.{GitHub, GitHubAccessToken, GitHubApp, GitHubMock}
  alias Ehos.EgressProxy

  @moduletag evidence: "D-222"

  @app %GitHubApp{client_id: "Iv23liFixture01", client_secret: "fixture-client-secret"}
  @token %GitHubAccessToken{value: "ghu_fixtureAccessToken0123456789"}
  @redirect_uri "https://ehos.example.com/github-accounts/callback"

  describe "exchange_code/5" do
    test "sends the code, the verifier and the app's credentials, and gives the access token" do
      test = self()

      Req.Test.stub(GitHub, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test, {:asked, conn.method, conn.host, conn.request_path, URI.decode_query(body)})
        send(test, {:accept, Plug.Conn.get_req_header(conn, "accept")})

        Req.Test.json(conn, %{
          "access_token" => "ghu_fixtureAccessToken0123456789",
          "refresh_token" => "ghr_fixtureRefreshToken",
          "token_type" => "bearer",
          "scope" => ""
        })
      end)

      assert exchange_code("fixture-code", "fixture-verifier", @redirect_uri, @app, opts()) ==
               {:ok, @token}

      assert_received {:asked, "POST", "github.com", "/login/oauth/access_token", form}

      assert form == %{
               "client_id" => "Iv23liFixture01",
               "client_secret" => "fixture-client-secret",
               "code" => "fixture-code",
               "code_verifier" => "fixture-verifier",
               "redirect_uri" => @redirect_uri
             }

      assert_received {:accept, ["application/json"]}
    end

    test "a code GitHub refuses gives no token" do
      Req.Test.stub(GitHub, fn conn ->
        Req.Test.json(conn, %{
          "error" => "bad_verification_code",
          "error_description" => "The code passed is incorrect or expired."
        })
      end)

      assert exchange_code("used-code", "fixture-verifier", @redirect_uri, @app, opts()) ==
               {:error, :code_refused}
    end

    test "GitHub refusing the app's credentials is GitHub unavailable, and the operator is told" do
      for {error, logged} <- [
            {"incorrect_client_credentials", "incorrect_client_credentials"},
            {"redirect_uri_mismatch", "redirect_uri_mismatch"},
            {"Not A Word\n", "unknown"}
          ] do
        Req.Test.stub(GitHub, &Req.Test.json(&1, %{"error" => error}))

        log =
          capture_log(fn ->
            assert exchange_code("fixture-code", "fixture-verifier", @redirect_uri, @app, opts()) ==
                     {:error, :github_unavailable}
          end)

        assert log =~ "GitHub refused the GitHub App's request for a token: #{logged}"
        refute log =~ "fixture-client-secret"
      end
    end

    test "an answer that holds no usable token is GitHub unavailable" do
      for answer <- [
            %{"access_token" => ""},
            %{"access_token" => 42},
            %{"access_token" => "has a space"},
            %{"access_token" => String.duplicate("a", 1_025)},
            %{"token_type" => "bearer"}
          ] do
        Req.Test.stub(GitHub, &Req.Test.json(&1, answer))

        assert exchange_code("fixture-code", "fixture-verifier", @redirect_uri, @app, opts()) ==
                 {:error, :github_unavailable}
      end
    end
  end

  describe "user/2" do
    test "reads who signed in, with the token as a bearer" do
      test = self()

      Req.Test.stub(GitHub, fn conn ->
        send(test, {:asked, conn.method, conn.host, conn.request_path})
        send(test, {:authorization, Plug.Conn.get_req_header(conn, "authorization")})
        Req.Test.json(conn, %{"id" => 583_231, "login" => "grace-gh", "name" => "Grace"})
      end)

      assert user(@token, opts()) == {:ok, %{id: 583_231, login: "grace-gh"}}
      assert_received {:asked, "GET", "api.github.com", "/user"}
      assert_received {:authorization, ["Bearer ghu_fixtureAccessToken0123456789"]}
    end

    test "an id that is not a positive integer fitting a bigint is GitHub unavailable" do
      for id <- [0, -1, 9_223_372_036_854_775_808, "583231", 1.5, nil] do
        Req.Test.stub(GitHub, &Req.Test.json(&1, %{"id" => id, "login" => "grace-gh"}))
        assert user(@token, opts()) == {:error, :github_unavailable}
      end
    end

    test "a login that is not a GitHub login is GitHub unavailable" do
      for login <- [
            "",
            "-grace",
            "grace gh",
            "dependabot[bot]",
            String.duplicate("a", 40),
            42,
            nil
          ] do
        Req.Test.stub(GitHub, &Req.Test.json(&1, %{"id" => 583_231, "login" => login}))
        assert user(@token, opts()) == {:error, :github_unavailable}
      end
    end

    test "an older login with a hyphen at the end or two together is one" do
      for login <- ["grace-", "gr--ace"] do
        Req.Test.stub(GitHub, &Req.Test.json(&1, %{"id" => 583_231, "login" => login}))
        assert user(@token, opts()) == {:ok, %{id: 583_231, login: login}}
      end
    end

    test "the longest GitHub login is one" do
      login = String.duplicate("a", 39)
      Req.Test.stub(GitHub, &Req.Test.json(&1, %{"id" => 583_231, "login" => login}))

      assert user(@token, opts()) == {:ok, %{id: 583_231, login: login}}
    end

    test "a token GitHub no longer accepts is GitHub unavailable" do
      Req.Test.stub(GitHub, fn conn ->
        conn |> Plug.Conn.put_status(401) |> Req.Test.json(%{"message" => "Bad credentials"})
      end)

      assert user(@token, opts()) == {:error, :github_unavailable}
    end
  end

  describe "revoke_grant/3" do
    test "revokes the whole grant with the app's credentials" do
      test = self()

      Req.Test.stub(GitHub, fn conn ->
        {:ok, body, conn} = Plug.Conn.read_body(conn)
        send(test, {:asked, conn.method, conn.host, conn.request_path, Jason.decode!(body)})
        send(test, {:authorization, Plug.Conn.get_req_header(conn, "authorization")})
        Plug.Conn.send_resp(conn, 204, "")
      end)

      assert revoke_grant(@token, @app, opts()) == :ok

      assert_received {:asked, "DELETE", "api.github.com", "/applications/Iv23liFixture01/grant",
                       %{"access_token" => "ghu_fixtureAccessToken0123456789"}}

      basic = "Basic " <> Base.encode64("Iv23liFixture01:fixture-client-secret")
      assert_received {:authorization, [^basic]}
    end

    test "any answer but 204 leaves the grant, as GitHub unavailable" do
      for status <- [200, 404, 422] do
        Req.Test.stub(GitHub, &Plug.Conn.send_resp(&1, status, ""))
        assert revoke_grant(@token, @app, opts()) == {:error, :github_unavailable}
      end
    end
  end

  describe "the bounds of every call" do
    test "a redirect is not followed" do
      test = self()

      Req.Test.stub(GitHub, fn conn ->
        send(test, :asked)

        conn
        |> Plug.Conn.put_resp_header("location", "https://elsewhere.example/user")
        |> Plug.Conn.send_resp(302, "")
      end)

      assert user(@token, opts()) == {:error, :github_unavailable}
      assert_received :asked
      refute_received :asked
    end

    test "a body over 64 KiB is not read" do
      padding = String.duplicate("a", 64 * 1_024)

      Req.Test.stub(GitHub, fn conn ->
        Req.Test.json(conn, %{"id" => 583_231, "login" => "grace-gh", "bio" => padding})
      end)

      assert user(@token, opts()) == {:error, :github_unavailable}
    end

    # `receive_timeout` bounds each wait alone; an answer a byte at a time stays inside it.
    test "an answer after the deadline is not waited for" do
      Req.Test.stub(GitHub, fn conn ->
        conn = Plug.Conn.send_chunked(conn, 200)

        Enum.reduce_while(1..100, conn, fn _byte, conn ->
          Process.sleep(20)

          case Plug.Conn.chunk(conn, " ") do
            {:ok, conn} -> {:cont, conn}
            {:error, _closed} -> {:halt, conn}
          end
        end)
      end)

      assert user(@token, opts(deadline_ms: 100)) == {:error, :github_unavailable}
    end

    test "a call is not retried" do
      test = self()

      Req.Test.stub(GitHub, fn conn ->
        send(test, :asked)
        Plug.Conn.send_resp(conn, 503, "")
      end)

      assert user(@token, opts()) == {:error, :github_unavailable}
      assert_received :asked
      refute_received :asked
    end

    test "GitHub not answering is GitHub unavailable" do
      Req.Test.stub(GitHub, &Req.Test.transport_error(&1, :econnrefused))

      assert exchange_code("fixture-code", "fixture-verifier", @redirect_uri, @app, opts()) ==
               {:error, :github_unavailable}

      assert user(@token, opts()) == {:error, :github_unavailable}
      assert revoke_grant(@token, @app, opts()) == {:error, :github_unavailable}
    end

    test "takes no option that lifts a bound" do
      assert_raise ArgumentError, fn -> user(@token, opts(receive_timeout: 60_000)) end
      assert_raise ArgumentError, fn -> user(@token, opts(redirect: true)) end
    end
  end

  describe "through the egress proxy (D-125)" do
    # A proxy of the test's own, which reads what the call asks it and refuses the tunnel, as
    # Squid refuses a host it does not admit.
    setup do
      {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true])
      {:ok, port} = :inet.port(listener)
      test = self()

      spawn_link(fn ->
        with {:ok, socket} <- :gen_tcp.accept(listener),
             {:ok, request} <- :gen_tcp.recv(socket, 0, 10_000) do
          send(test, {:proxy_asked, request})
          _ = :gen_tcp.send(socket, "HTTP/1.1 403 Forbidden\r\ncontent-length: 0\r\n\r\n")
          :gen_tcp.close(socket)
        end
      end)

      on_exit(fn -> :gen_tcp.close(listener) end)
      %{port: port}
    end

    test "asks the proxy for a tunnel to GitHub's API, and a refusal is GitHub unavailable", c do
      options = EgressProxy.request_options({"127.0.0.1", c.port})

      assert user(@token, options) == {:error, :github_unavailable}
      assert_received {:proxy_asked, "CONNECT api.github.com:443 " <> _}
    end
  end

  test "the access token does not show when it is inspected" do
    refute inspect(@token) =~ "ghu_"
    refute inspect({:ok, @token}) =~ "fixtureAccessToken"
  end

  test "the tests' implementation is the mock" do
    assert GitHub.current() == GitHubMock
  end

  # Req.Test's stand-in for GitHub.
  defp opts(more \\ []), do: Keyword.put(more, :plug, {Req.Test, GitHub})
end
