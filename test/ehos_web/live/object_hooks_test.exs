defmodule EhosWeb.ObjectHooksTest do
  # The application, the installation and the account each read their object and its tabs, and
  # each tab shows only to whom the page behind it lets in (D-223, D-82).
  use Ehos.DataCase, async: true, group: :office_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias EhosWeb.ObjectHooks

  @moduletag evidence: "D-223"

  defp mount(object, person, params \\ %{}) do
    socket = %Phoenix.LiveView.Socket{
      assigns: %{__changed__: %{}, flash: %{}, current_scope: Scope.for_person(person)}
    }

    ObjectHooks.on_mount(object, params, %{}, socket)
  end

  defp tabs({:cont, socket}),
    do: for(tab <- socket.assigns.object.tabs, do: {tab.id, tab.to})

  # D-230: each page of a tab is under its object's address and the tab's segment; Overview is the
  # object's address itself.
  defp assert_under({:cont, socket}, root, others \\ []) do
    for tab <- socket.assigns.object.tabs,
        path <- [URI.parse(tab.to).path | tab.paths],
        path not in others do
      if tab.id == "overview" do
        assert path == root
      else
        under = "#{root}/#{tab.id}"

        assert path == under or String.starts_with?(path, under <> "/"),
               "#{path} is not under #{under}"
      end
    end
  end

  describe "the installation" do
    test "an operator sees each tab, each linked to the page that shows it now" do
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")

      assert {:cont, socket} = result = mount(:installation, operator)
      assert socket.assigns.object.kind == :installation
      assert socket.assigns.object.title == Ehos.Installation.display_name()

      assert tabs(result) == [
               {"overview", "/installation"},
               {"environments", "/installation/environments"},
               {"templates", "/installation/templates"},
               {"resources", "/installation/resources"},
               {"domains", "/installation/domains"},
               {"logs", "/installation/logs"},
               {"audit", "/installation/audit"}
             ]
    end

    test "a registrar sees only the tabs whose pages let them in" do
      registrar = person_fixture()
      bind_role(registrar, "ehos.registrar")

      assert tabs(mount(:installation, registrar)) == [
               {"overview", "/installation"},
               {"environments", "/installation/environments"},
               {"templates", "/installation/templates"},
               {"resources", "/installation/resources"},
               {"domains", "/installation/domains"}
             ]
    end

    test "an administrator also sees the AI assistant clients, and Mail for ehos.mail.manage" do
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")
      tabs = tabs(mount(:installation, administrator))

      assert {"assistant-clients", "/installation/assistant-clients"} in tabs
      assert {"mail", "/installation/mail"} in tabs
    end

    @tag evidence: "D-230"
    test "each of its pages is under /installation and its tab's segment" do
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")
      assert_under(mount(:installation, administrator), "/installation")
    end

    @tag evidence: "#2343"
    test "the roles of the person are read once in a mount, for every hook that asks" do
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")

      {{:cont, socket}, sources} =
        Ehos.Queries.made(fn ->
          {:cont, socket} = mount(:installation, operator)
          {:cont, _socket} = EhosWeb.Authorize.on_mount(:console, %{}, %{}, socket)
          ObjectHooks.on_mount(:account, %{}, %{}, socket)
        end)

      assert Enum.count(sources, &(&1 == "role_bindings")) == 1
      assert {"roles", "/account/roles"} in tabs({:cont, socket})
    end

    test "someone who may open none of its tabs is sent home, and the refusal is recorded" do
      assert {:halt, socket} = mount(:installation, person_fixture())

      assert socket.redirected == {:redirect, %{to: "/", status: 302}}

      assert [%Ehos.Audit.Event{action: "page.open", outcome: :refused}] =
               Repo.all(Ehos.Audit.Event)
    end
  end

  describe "an application" do
    setup do
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")
      %{administrator: administrator, version: submit_manifest!(administrator)}
    end

    test "its administrator sees each tab", %{administrator: administrator} do
      assert {:cont, socket} = result = mount(:application, administrator, %{"name" => "office"})
      assert socket.assigns.application.name == "office"
      assert socket.assigns.object.title == "office"

      assert Enum.map(tabs(result), &elem(&1, 0)) ==
               ~w(overview promotions environments previews access domains secrets logs settings)

      assert {"logs", "/applications/office/logs"} in tabs(result)
    end

    # The role bindings of Access link to the page of no object, where it is.
    @tag evidence: "D-230"
    test "each of its pages is under the application and its tab's segment", c do
      assert_under(
        mount(:application, c.administrator, %{"name" => "office"}),
        "/applications/office",
        ["/bindings"]
      )
    end

    test "someone who reads only its logs sees the tab Logs alone", %{version: version} do
      reader = person_fixture()
      bind_role(reader, "ehos.log_reader", {:application, version.application_id})

      assert tabs(mount(:application, reader, %{"name" => "office"})) ==
               [{"logs", "/applications/office/logs"}]
    end

    test "someone who deploys it sees its secrets, but not its roles" do
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")

      ids = Enum.map(tabs(mount(:application, operator, %{"name" => "office"})), &elem(&1, 0))

      assert "secrets" in ids
      refute "access" in ids
    end

    test "someone with no role in it is sent home" do
      assert {:halt, socket} = mount(:application, person_fixture(), %{"name" => "office"})
      assert socket.redirected == {:redirect, %{to: "/", status: 302}}
    end
  end

  describe "the account" do
    test "someone who may open the console sees each of its tabs" do
      person = person_fixture()
      Ehos.Authority.bind_member(person)

      assert {:cont, socket} = result = mount(:account, person)
      assert socket.assigns.object.title == person.email

      assert tabs(result) == [
               {"roles", "/account/roles"},
               {"profile", "/account/profile"},
               {"sign-ins", "/account/sign-ins"},
               {"second-factor", "/account/second-factor"},
               {"assistants", "/account/assistants"},
               {"credentials", "/account/credentials"},
               {"data-sessions", "/account/data-sessions"},
               {"activity", "/account/activity"}
             ]
    end

    @tag evidence: "D-131"
    test "someone who may not open the console sees only its settings" do
      assert tabs(mount(:account, person_fixture())) == [
               {"profile", "/account/profile"},
               {"sign-ins", "/account/sign-ins"},
               {"second-factor", "/account/second-factor"}
             ]
    end

    @tag evidence: "D-230"
    test "each of its pages is under /account and its tab's segment" do
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")
      assert_under(mount(:account, administrator), "/account")
    end

    test "someone signed out is sent to sign in" do
      assert {:halt, socket} = mount(:account, nil)
      assert socket.redirected == {:redirect, %{to: "/people/log-in", status: 302}}
    end
  end
end
