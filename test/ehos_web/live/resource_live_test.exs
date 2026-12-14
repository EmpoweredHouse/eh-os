defmodule EhosWeb.ResourceLiveTest do
  # D-170 in the console: a database outside the installation on the Resources page and on its own
  # page, with what its last check found, and its groups' members only for a manager.
  use EhosWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Hammox

  alias Ehos.Resources.ClusterMock

  @moduletag evidence: "D-170"

  setup :verify_on_exit!

  @group %{
    "name" => "ehos_ledger_production_read",
    "members" => 1,
    "listed" => [%{"role" => "member-7f3q", "admin" => false, "inherit" => true, "set" => false}]
  }

  setup %{conn: conn} do
    manager = person_fixture()
    bind_role(manager, "ehos.platform_operator")
    %{conn: conn, manager: manager}
  end

  describe "/installation/resources" do
    test "says where each resource is, and the state of a database outside's check", c do
      instance = resource_fixture()
      fit = resource_fixture(provider: "external")
      failing = resource_fixture(provider: "external")
      unchecked = resource_fixture(provider: "external")
      unlisted = resource_fixture(provider: "external", listed: false)

      mock_resource_objects(
        {:ok, [ehos_resource_object(fit, :fit), ehos_resource_object(failing, :not_fit)]}
      )

      {:ok, view, _html} = c.conn |> log_in_person(c.manager) |> live(~p"/installation/resources")

      assert has_element?(view, "#resources-#{instance.id}-provider", "In the installation")
      refute has_element?(view, "#resources-#{instance.id}-address")
      refute has_element?(view, "#resources-#{instance.id}-check")

      assert has_element?(view, "#resources-#{fit.id}-provider", "Outside the installation")

      assert has_element?(
               view,
               "#resources-#{fit.id}-address",
               "billing-db.example.com:5432/apps"
             )

      assert has_element?(view, "#resources-#{fit.id}-check", "Passes")
      assert has_element?(view, "#resources-#{fit.id}-checked-at", " UTC")
      assert has_element?(view, "#resources-#{failing.id}-check", "Does not pass")
      assert has_element?(view, "#resources-#{unchecked.id}-check", "Not checked yet")
      refute has_element?(view, "#resources-#{unchecked.id}-not-listed")
      assert has_element?(view, "#resources-#{unlisted.id}-check", "Does not pass")
      assert has_element?(view, "#resources-#{unlisted.id}-not-listed")

      assert has_element?(
               view,
               ~s|#resources-#{fit.id}-open[href="/installation/resources/#{fit.name}"]|
             )
    end
  end

  describe "/installation/resources/:name" do
    test "shows a database outside: its address, what EHOS does not do, the check by line", c do
      resource = resource_fixture(provider: "external")
      environment = environment_fixture(%{type: "production"})
      binding = default_binding_fixture(environment, resource)
      mock_resource_object({:ok, ehos_resource_object(resource, :not_fit, [@group])})

      {:ok, view, _html} =
        c.conn |> log_in_person(c.manager) |> live(~p"/installation/resources/#{resource.name}")

      assert has_element?(view, "#resource-address", "billing-db.example.com:5432/apps")
      assert has_element?(view, "#resource-backups", "EHOS takes no backup of this database")
      assert has_element?(view, "#resource-access", "does not decide or record who reaches")
      assert has_element?(view, "#resource-check-state", "Does not pass")
      assert has_element?(view, "#resource-check-message", "The certificate does not verify.")
      assert has_element?(view, "#check-line-reachable", "The server answers")
      assert has_element?(view, "#check-line-certificate", "Failed")
      assert has_element?(view, "#group-ehos_ledger_production_read-members", "member-7f3q")
      assert has_element?(view, "#bound-#{binding.id}", environment.name)
    end

    # D-192: the installation's values mark it gone for good, which the operator says.
    test "says a database outside that is marked gone, with the operator's message", c do
      resource = resource_fixture(provider: "external")
      mock_resource_object({:ok, ehos_resource_object(resource, :gone)})

      {:ok, view, _html} =
        c.conn |> log_in_person(c.manager) |> live(~p"/installation/resources/#{resource.name}")

      assert has_element?(view, "#resource-check-state", "Gone")
      assert has_element?(view, "#resource-check-message", "mark it gone for good")
      assert has_element?(view, "#no-check-lines")
    end

    test "shows the groups' members only to a person who manages resources", c do
      resource = resource_fixture(provider: "external")
      mock_resource_object({:ok, ehos_resource_object(resource, :fit, [@group])})

      {:ok, view, html} =
        c.conn
        |> log_in_person(platform_viewer_fixture())
        |> live(~p"/installation/resources/#{resource.name}")

      assert has_element?(view, "#group-ehos_ledger_production_read-hidden")
      refute has_element?(view, "#group-ehos_ledger_production_read-members")
      refute html =~ "member-7f3q"
    end

    test "says a check that has not run, and has no check for an instance", c do
      outside = resource_fixture(provider: "external")
      mock_resource_object({:error, :not_found})
      conn = log_in_person(c.conn, c.manager)

      {:ok, view, _html} = live(conn, ~p"/installation/resources/#{outside.name}")
      assert has_element?(view, "#resource-check-state", "Not checked yet")
      assert has_element?(view, "#no-check-lines")

      {:ok, view, _html} = live(conn, ~p"/installation/resources/#{resource_fixture().name}")
      refute has_element?(view, "#resource-check")
      refute has_element?(view, "#resource-outside")
      assert has_element?(view, "#no-resource-bindings")
    end

    test "is refused to a person who holds no platform capability", c do
      resource = resource_fixture(provider: "external")

      assert {:error, {:redirect, _to}} =
               c.conn
               |> log_in_person(person_fixture())
               |> live(~p"/installation/resources/#{resource.name}")
    end

    test "goes back to the list for a name EHOS does not have", c do
      assert {:error, {:live_redirect, %{to: "/installation/resources"}}} =
               c.conn |> log_in_person(c.manager) |> live(~p"/installation/resources/nothing")
    end
  end

  # A page reads the cluster when it is rendered and again when it connects.
  defp mock_resource_object(answer),
    do: stub(ClusterMock, :resource_object, fn _name -> answer end)

  defp mock_resource_objects(answer), do: stub(ClusterMock, :resource_objects, fn -> answer end)
end
