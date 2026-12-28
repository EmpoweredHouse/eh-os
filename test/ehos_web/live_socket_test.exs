defmodule EhosWeb.LiveSocketTest do
  # D-261: only a signed-in person opens a live connection, over a WebSocket and over long-poll. A
  # refusal keeps nothing, so whoever has no account holds no memory of the console by connecting. Not
  # async: a connection is opened in a process of the server, which reads this test's mocks and rows.
  use EhosWeb.ConnCase, async: false

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Hammox, only: [set_mox_global: 1]

  alias Ehos.Accounts
  alias Ehos.Accounts.{PersonToken, Scope}
  alias Ehos.Repo
  alias EhosWeb.{Endpoint, LiveConnection}

  @moduletag evidence: "D-261"

  setup :set_mox_global

  setup do
    server = start_supervised!({Bandit, LiveConnection.server_options()})
    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)
    %{port: port}
  end

  describe "a connection is refused" do
    test "to a browser with no cookie", c do
      refused(build_conn(), c.port)
    end

    test "to a visitor, whose session holds no sign-in", c do
      refused(get(build_conn(), ~p"/people/log-in"), c.port)
    end

    test "to a person whose password waits for a second factor", c do
      person = person_fixture() |> set_password()
      _factor = Ehos.SecondFactorFixtures.second_factor_fixture(person)

      asked =
        post(build_conn(), ~p"/people/log-in", %{
          "person" => %{"email" => person.email, "password" => valid_person_password()}
        })

      assert get_session(asked, :second_factor)
      asked |> recycle() |> get(~p"/people/second-factor") |> refused(c.port)
    end

    test "to a browser whose session ended", c do
      page = signed_in(person_fixture())
      Repo.delete_all(from t in PersonToken, where: t.token == ^get_session(page, :person_token))

      refused(page, c.port)
    end

    test "to a disabled person's browser", c do
      person = person_fixture()
      page = signed_in(person)
      administrator = person_fixture()
      Ehos.AuthorityFixtures.bind_role(administrator, "ehos.administrator")
      {:ok, _disabled} = Accounts.disable_person(Scope.for_person(administrator), person)

      refused(page, c.port)
    end

    test "to a signed-in browser without the page's CSRF token", c do
      refused(signed_in(person_fixture()), c.port, %{"_csrf_token" => ""})
    end
  end

  describe "a signed-in person's connection" do
    test "is accepted, and a sign-out closes the WebSocket", c do
      page = signed_in_with_password()
      assert {"101", socket} = LiveConnection.web_socket(page, c.port)

      # The server answers 101 first and starts the socket then, which an answer to a heartbeat shows.
      :ok = LiveConnection.heartbeat(socket)

      page |> recycle() |> delete(~p"/people/log-out")

      # A close frame with the code 1000, after which LiveView loads the page again.
      assert {0x88, <<1000::16, _reason::binary>>} = LiveConnection.frame(socket)
    end

    test "is accepted, and a sign-out ends the long-poll session" do
      page = signed_in_with_password()
      assert %{"status" => 410, "token" => token} = LiveConnection.long_poll(page)

      page |> recycle() |> delete(~p"/people/log-out")

      # The session's process is gone, so its token opens nothing, and the browser is a visitor.
      assert %{"status" => 403} =
               LiveConnection.long_poll(page, %{"token" => token})
    end
  end

  # D-257: that session opens the page that adds a second factor alone, which is a live page.
  test "the connection of a person who must add a second factor is accepted, for that page", c do
    person = person_fixture()
    page = build_conn() |> log_in_person(person)
    :ok = Accounts.put_second_factor_requirement!(Date.utc_today(), person_fixture())
    page = get(page, ~p"/account/second-factor")
    assert html_response(page, 200)

    assert {"101", socket} = LiveConnection.web_socket(page, c.port)
    :ok = LiveConnection.heartbeat(socket)
    assert %{"status" => 410} = LiveConnection.long_poll(page)
  end

  describe "the console" do
    test "serves one socket, the one that asks for a sign-in" do
      assert [{"/live", EhosWeb.LiveSocket, _options}] = Endpoint.__sockets__()
    end

    test "has no live page that a visitor may open, as it would never connect" do
      hooks_of_a_session = [
        {EhosWeb.PersonAuth, :require_authenticated},
        {EhosWeb.PersonAuth, :require_authenticated_or_second_factor_due}
      ]

      live =
        for %{metadata: %{phoenix_live_view: {_view, _action, _opts, session}}} = route <-
              Phoenix.Router.routes(EhosWeb.Router),
            into: %{},
            do: {route.path, Enum.map(session.extra[:on_mount] || [], & &1.id)}

      assert Map.has_key?(live, "/account/profile")

      open =
        for {path, hooks} <- live, not Enum.any?(hooks_of_a_session, &(&1 in hooks)), do: path

      assert open == []
    end
  end

  defp signed_in(person), do: build_conn() |> log_in_person(person) |> get(~p"/")

  # Through the log-in itself, which names the socket that a sign-out closes.
  defp signed_in_with_password do
    person = person_fixture() |> set_password()
    Ehos.Authority.bind_member(person)

    build_conn()
    |> post(~p"/people/log-in", %{
      "person" => %{"email" => person.email, "password" => valid_person_password()}
    })
    |> recycle()
    |> get(~p"/")
  end

  # Refused on both transports, the WebSocket before its upgrade. Long-poll says 403 in its body,
  # and gives no token, so no session of it is kept.
  defp refused(page, port, params \\ %{}) do
    assert {"403", socket} = LiveConnection.web_socket(page, port, params)
    :gen_tcp.close(socket)
    assert LiveConnection.long_poll(page, params) == %{"status" => 403}
  end
end
