defmodule Ehos.SignIn.ClientTest do
  use ExUnit.Case, async: true

  alias Ehos.SignIn.Client

  @moduletag evidence: "D-89"

  doctest Ehos.SignIn.Client

  test "the terminal's sign-in lives seven days, three unused; a page's twelve hours, one unused" do
    assert Client.limits(Client.terminal()) == %{absolute: 7 * 86_400, idle: 3 * 86_400}
    assert Client.limits(:workload) == %{absolute: 12 * 3600, idle: 3600}
  end

  test "the terminal is public: no key, no address, no application, no resource" do
    terminal = Client.terminal()

    assert Client.terminal?(terminal)
    assert terminal.client_id == Client.terminal_id()
    assert terminal.jwks == %{"keys" => []}
    assert is_nil(terminal.redirect_uri) and is_nil(terminal.own)
    assert terminal.resources == %{}
    refute Client.reads_people?(terminal)
  end

  test "a loopback redirect has a port, the path /callback, and nothing after it" do
    for uri <- [
          "http://127.0.0.1:0/callback",
          "http://127.0.0.1:080/callback",
          "http://127.0.0.1:53682/callback/",
          "http://127.0.0.1:53682/callback#x",
          "http://127.0.0.2:53682/callback",
          "http://user@127.0.0.1:53682/callback",
          nil
        ] do
      refute Client.loopback?(uri), inspect(uri)
    end
  end
end
