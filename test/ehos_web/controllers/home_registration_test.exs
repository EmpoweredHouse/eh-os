defmodule EhosWeb.HomeRegistrationTest do
  # While the installation waits for a license, Home starts with it for everyone, and leads
  # whoever may open the License page there. The tests start no Ehos.Licensing.Node, so no
  # license is in force here; Ehos.Licensing.NodeTest shows that one in force ends the wait.
  use EhosWeb.ConnCase, async: true, group: :licensing

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Hammox

  alias Ehos.Licensing.ServerMock

  @moduletag evidence: "D-212"

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    %{administrator: administrator}
  end

  test "Home starts with the missing license, and leads an administrator to the License page",
       c do
    serve_license_server()

    home = c.conn |> log_in_person(c.administrator) |> home()

    assert home |> LazyHTML.query("main #no-license + #for-you") |> Enum.count() == 1

    assert home
           |> LazyHTML.query(~s(#no-license a#no-license-register[href="/installation/license"]))
           |> Enum.count() == 1

    assert home |> LazyHTML.query("#no-license #no-license-how") |> Enum.count() == 1
    assert home |> LazyHTML.query("#no-license-ask") |> Enum.empty?()
  end

  test "Home tells someone who may not register that no license is in force, with no way there",
       c do
    serve_license_server()
    person = person_fixture()
    bind_role(person, "ehos.application_administrator")

    home = c.conn |> log_in_person(person) |> home()

    assert home |> LazyHTML.query("main #no-license + #for-you") |> Enum.count() == 1
    assert home |> LazyHTML.query("#no-license-register") |> Enum.empty?()

    assert LazyHTML.text(LazyHTML.query(home, "#no-license")) =~
             "An administrator of the installation"
  end

  test "an installation with no license server says nothing about a license on Home", c do
    home = c.conn |> log_in_person(c.administrator) |> home()

    assert home |> LazyHTML.query("#no-license") |> Enum.empty?()
  end

  defp home(conn),
    do: conn |> get(~p"/") |> html_response(200) |> LazyHTML.from_document()

  defp serve_license_server,
    do: stub(ServerMock, :address, fn -> "https://get-license.empowered.house" end)
end
