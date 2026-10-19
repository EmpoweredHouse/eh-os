defmodule EhosWeb.BindingsLiveTest do
  use EhosWeb.ConnCase, async: true

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding
  alias Ehos.Repo

  @moduletag evidence: "D-31"

  setup %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator)
    staging = environment_fixture(%{name: "staging"})
    production = environment_fixture(%{name: "production"})
    admin = Scope.for_person(administrator)
    {:ok, _} = Applications.activate(admin, version, staging)
    {:ok, _} = Applications.activate(admin, version, production)

    %{
      conn: conn,
      administrator: administrator,
      app: version.application_id,
      staging: staging,
      production: production
    }
  end

  defp open(conn, person) do
    {:ok, view, _html} = conn |> log_in_person(person) |> live(~p"/bindings")
    view
  end

  # The form, which the list opens in its place.
  defp open_form(conn, person) do
    {:ok, view, _html} = conn |> log_in_person(person) |> live(~p"/bindings?new")
    view
  end

  # #295: the role is picked from the list, and where it holds follows from it: the scope sent is
  # one the form shows for that role, never one added to the request.
  defp bind(view, principal, role, scope) do
    choose(view, role)

    if has_element?(view, "#binding_scope_only") do
      assert has_element?(view, ~s(#binding_scope_value[value="#{scope}"]))

      view
      |> form("#bind-form", binding: %{principal_id: principal.id})
      |> render_submit()
    else
      view
      |> form("#bind-form", binding: %{principal_id: principal.id, scope: scope})
      |> render_submit()
    end
  end

  # The picker sends its choice with the form's change, as its hook dispatches it (D-86). The list
  # opens the form in its place.
  defp choose(view, role) do
    if has_element?(view, "#new-binding"), do: view |> element("#new-binding") |> render_click()
    assert has_element?(view, option(role)), "#{role} is not offered"
    view |> element("#bind-form") |> render_change(%{binding: %{role_key: role}})
  end

  defp option(role), do: "#role-listbox [role=option][data-value='#{role}']"

  test "an administrator binds an application role in one environment, and sees it listed", c do
    grace = person_fixture()
    view = open(c.conn, c.administrator)

    bind(view, grace, "taxvision.accountant", "application:#{c.app}:#{c.staging.id}")

    binding = Repo.get_by!(RoleBinding, principal_id: grace.id)
    assert has_element?(view, "#bindings-#{binding.id}", grace.email)
    assert has_element?(view, "#bindings-#{binding.id}", "taxvision in staging")
  end

  describe "choosing the role (#295)" do
    test "lists the roles grouped, each with its title and what it grants", c do
      view = open_form(c.conn, c.administrator)

      assert has_element?(view, "#role-listbox .eh-listbox-group-label", "Platform")
      assert has_element?(view, "#role-listbox .eh-listbox-group-label", "taxvision")
      assert has_element?(view, option("ehos.administrator"))

      [row] =
        view
        |> render()
        |> LazyHTML.from_document()
        |> LazyHTML.query(option("taxvision.accountant"))
        |> Enum.to_list()

      # The title is the role's label from the contract; the subtitle, its name and what it grants.
      assert LazyHTML.text(row) =~ "taxvision.accountant — "
    end

    test "an application role is offered only where its version is in force", c do
      view = open(c.conn, c.administrator)
      choose(view, "taxvision.accountant")

      options =
        view
        |> render()
        |> LazyHTML.from_document()
        |> LazyHTML.query("#binding_scope option[value]")
        |> Enum.map(&(&1 |> LazyHTML.attribute("value") |> List.first()))
        |> Enum.reject(&(&1 == ""))

      assert Enum.sort(options) ==
               Enum.sort([
                 "application:#{c.app}:#{c.staging.id}",
                 "application:#{c.app}:#{c.production.id}"
               ])
    end

    test "a role two versions describe differently is a row for each, saying where", c do
      document =
        manifest_fixture()
        |> Map.update!("roles", fn roles ->
          Enum.map(roles, fn
            %{"name" => "taxvision.accountant"} = role -> %{role | "label" => "Główna księgowa"}
            role -> role
          end)
        end)

      version = submit_manifest!(c.administrator, document)
      admin = Scope.for_person(c.administrator)
      production = Repo.get!(Ehos.Environments.Environment, c.production.id)
      {:ok, _} = Applications.activate(admin, version, production)

      view = open_form(c.conn, c.administrator)

      rows =
        view
        |> render()
        |> LazyHTML.from_document()
        |> LazyHTML.query("#role-listbox [role=option][data-value^='taxvision.accountant']")

      texts = Enum.map(rows, &LazyHTML.text/1)

      assert length(texts) == 2
      assert Enum.any?(texts, &(&1 =~ "Główna księgowa (taxvision in production)"))
      assert Enum.any?(texts, &(&1 =~ "(taxvision in staging)"))
    end

    test "a role chosen and then no longer offered, after the page reloads, is chosen no more",
         c do
      grace = person_fixture()
      view = open(c.conn, c.administrator)
      bind(view, grace, "ehos.people_reader", "platform")
      binding = Repo.get_by!(RoleBinding, principal_id: grace.id)

      choose(view, "taxvision.accountant")
      assert has_element?(view, "#binding_scope:not([disabled])")

      # A version whose role is another, in force in both environments: the one chosen can be
      # bound nowhere now.
      document =
        Map.update!(manifest_fixture(), "roles", fn roles ->
          Enum.map(roles, fn
            %{"name" => "taxvision.accountant"} = role ->
              %{role | "name" => "taxvision.bookkeeper"}

            role ->
              role
          end)
        end)

      version = submit_manifest!(c.administrator, document)
      admin = Scope.for_person(c.administrator)

      for environment <- [c.staging, c.production] do
        {:ok, _} = Applications.activate(admin, version, environment)
      end

      # Unbinding reloads what the page offers.
      render_hook(view, "unbind", %{"id" => binding.id})

      refute has_element?(view, option("taxvision.accountant"))
      assert has_element?(view, "#role-control .eh-picker-placeholder")
      assert has_element?(view, "#binding_scope[disabled]")
    end

    test "a key the page did not offer is decided as its role, without the suffix of a description",
         c do
      grace = person_fixture()
      view = open(c.conn, c.administrator)

      render_hook(view, "bind", %{
        "binding" => %{
          "principal_id" => grace.id,
          "role_key" => "taxvision.accountant~9",
          "scope" => "application:#{c.app}:#{c.staging.id}"
        }
      })

      assert %RoleBinding{role: "taxvision.accountant"} =
               Repo.get_by!(RoleBinding, principal_id: grace.id)
    end

    @tag evidence: "D-105"
    test "the process owner is offered only where it approves, never in staging", c do
      live = environment_fixture(%{type: "production"})
      view = open(c.conn, c.administrator)
      choose(view, "ehos.process_owner")

      assert has_element?(view, "#binding_scope option", "taxvision in #{live.name}")
      assert has_element?(view, "#binding_scope option", "the whole platform")
      refute has_element?(view, "#binding_scope option", "taxvision in staging")
    end

    test "a role that holds in one place alone is bound there without asking", c do
      view = open(c.conn, c.administrator)
      choose(view, "ehos.people_reader")

      assert has_element?(view, "#binding_scope_only", "the whole platform")
      refute has_element?(view, "#binding_scope")
    end

    test "a form sent with no role says so, and records nothing", c do
      grace = person_fixture()
      view = open_form(c.conn, c.administrator)
      before = Repo.aggregate(Event, :count)

      html = view |> form("#bind-form", binding: %{principal_id: grace.id}) |> render_submit()

      assert html =~ "Choose a role."
      assert Repo.aggregate(Event, :count) == before
    end

    test "the role chosen comes back with a form recovered after a reconnect", c do
      view = open_form(c.conn, c.administrator)

      view
      |> form("#bind-form")
      |> render_change(%{"binding" => %{"role_key" => "ehos.people_reader"}})

      assert has_element?(view, "#binding_scope_only", "the whole platform")
    end

    test "the person chosen stays chosen when the role is", c do
      grace = person_fixture()
      view = open_form(c.conn, c.administrator)

      view |> form("#bind-form", binding: %{principal_id: grace.id}) |> render_change()
      choose(view, "taxvision.accountant")

      assert has_element?(view, ~s(#binding_principal_id option[selected][value="#{grace.id}"]))
    end
  end

  # #177: what binding an application role grants, before it is bound.
  test "the application roles in force are shown with what each grants", c do
    view = open(c.conn, c.administrator)

    role = ~s(#application-roles .role[data-role="taxvision.accountant"])
    assert has_element?(view, "#application-roles", "taxvision in staging")
    assert has_element?(view, "#application-roles", "taxvision in production")
    assert has_element?(view, role)

    assert has_element?(
             view,
             ~s(#application-roles [data-capability="taxvision.retrigger_verification"]),
             "Ponowienie weryfikacji rejestrowej"
           )
  end

  test "an application administrator is not offered ehos.administrator, and binding it is refused",
       c do
    app_admin = person_fixture()
    bind_role(app_admin, "ehos.application_administrator", {:application, c.app})
    view = open(c.conn, app_admin)

    # FM-17: they hold less than it grants anywhere they manage, so the list has it nowhere.
    refute has_element?(view, option("ehos.administrator"))

    render_hook(view, "bind", %{
      "binding" => %{
        "principal_id" => app_admin.id,
        "role_key" => "ehos.administrator",
        "scope" => "application:#{c.app}"
      }
    })

    assert has_element?(view, "#flash-error", "every capability ehos.administrator grants")
    refute Repo.get_by(RoleBinding, principal_id: app_admin.id, role: "ehos.administrator")
  end

  test "a scope the binder was not offered is refused", c do
    staging_admin = person_fixture()

    bind_role(
      staging_admin,
      "ehos.application_administrator",
      {:application, c.app, c.staging.id}
    )

    view = open(c.conn, staging_admin)
    grace = person_fixture()
    choose(view, "taxvision.accountant")
    assert has_element?(view, "#binding_scope_only", "taxvision in staging")

    refute has_element?(
             view,
             "#bind-form option[value='application:#{c.app}:#{c.production.id}']"
           )

    html =
      render_submit(view, "bind", %{
        "binding" => %{
          "principal_id" => grace.id,
          "role_key" => "taxvision.accountant",
          "scope" => "application:#{c.app}:#{c.production.id}"
        }
      })

    assert html =~ "needs ehos.role_binding.manage"
    refute Repo.get_by(RoleBinding, principal_id: grace.id)
  end

  test "an administrator of one environment sees only the bindings there", c do
    grace = person_fixture()
    in_staging = bind_role(grace, "taxvision.accountant", {:application, c.app, c.staging.id})

    in_production =
      bind_role(grace, "taxvision.accountant", {:application, c.app, c.production.id})

    staging_admin = person_fixture()

    bind_role(
      staging_admin,
      "ehos.application_administrator",
      {:application, c.app, c.staging.id}
    )

    view = open(c.conn, staging_admin)

    assert has_element?(view, "#bindings-#{in_staging.id}")
    refute has_element?(view, "#bindings-#{in_production.id}")
  end

  test "unbinding removes the row, and the last administrator is kept", c do
    grace = person_fixture()
    binding = bind_role(grace, "taxvision.accountant", {:application, c.app, c.staging.id})
    [own] = Repo.all_by(RoleBinding, principal_id: c.administrator.id)
    view = open(c.conn, c.administrator)

    view |> element("#unbind-#{binding.id}") |> render_click()
    refute has_element?(view, "#bindings-#{binding.id}")

    html = view |> element("#unbind-#{own.id}") |> render_click()
    assert html =~ "last administrator"
    assert has_element?(view, "#bindings-#{own.id}")
  end

  @tag evidence: "D-32"
  test "a binding whose role the version in force no longer has is marked", c do
    grace = person_fixture()
    binding = bind_role(grace, "taxvision.accountant", {:application, c.app, c.staging.id})

    renamed = put_in(manifest_fixture(), ["roles", Access.at(0), "name"], "taxvision.bookkeeper")
    version = submit_manifest!(c.administrator, renamed)
    {:ok, _} = Applications.activate(Scope.for_person(c.administrator), version, c.staging)

    view = open(c.conn, c.administrator)

    assert has_element?(view, "#bindings-#{binding.id} .role-gone")
  end

  @tag evidence: "D-47"
  test "an agent's binding its owner no longer covers is marked", c do
    owner = person_fixture()
    owners = bind_role(owner, "taxvision.accountant", {:application, c.app, c.staging.id})
    {:ok, agent} = Ehos.Agents.create_agent(Scope.for_person(owner), "month-closer")
    agents = bind_role(agent, "taxvision.accountant", {:application, c.app, c.staging.id})

    refute has_element?(open(c.conn, c.administrator), "#bindings-#{agents.id} .beyond-owner")

    view = open(c.conn, c.administrator)
    view |> element("#unbind-#{owners.id}") |> render_click()
    # The page itself, not only a new one, shows what the removal did to the agent.
    assert has_element?(view, "#bindings-#{agents.id} .beyond-owner")
    assert has_element?(open(c.conn, c.administrator), "#bindings-#{agents.id} .beyond-owner")
  end

  @tag evidence: "D-47"
  test "a binder who cannot invite is not told whether a link ended", c do
    manager = person_fixture()
    bind_role(manager, "ehos.application_administrator", {:application, c.app})
    invited = unconfirmed_person_fixture()
    {:ok, _person, _token} = Ehos.Accounts.invite_person(invited.email)
    view = open(c.conn, manager)

    html = bind(view, invited, "taxvision.accountant", "application:#{c.app}:#{c.staging.id}")

    assert html =~ "Bound taxvision.accountant."
    refute html =~ "sign-in link"
  end

  # The list is not rendered while the form is open, so what was streamed to it then is gone.
  test "lists the bindings again when the form is left", c do
    own = Repo.get_by!(RoleBinding, principal_id: c.administrator.id)
    view = open_form(c.conn, c.administrator)
    refute has_element?(view, "#bindings")

    view |> element("#back-to-bindings") |> render_click()

    assert_patch(view, ~p"/bindings")
    assert has_element?(view, "#bindings-#{own.id}")
  end

  test "a crafted bind or unbind event is refused, not a crash", c do
    view = open_form(c.conn, c.administrator)

    render_hook(view, "bind", %{
      "binding" => %{"principal_id" => %{"x" => "y"}, "role_key" => %{}, "scope" => ["a"]}
    })

    # A role that is not text is no role: nothing is asked for, and nothing recorded.
    assert has_element?(view, "#flash-error", "Choose a role.")

    render_hook(view, "bind", %{
      "binding" => %{
        "principal_id" => %{"x" => "y"},
        "role_key" => "ehos.people_reader",
        "scope" => ["a"]
      }
    })

    # The scope it sent is none the page offered, which is the first refusal.
    assert has_element?(view, "#flash-error", "ehos.role_binding.manage")

    for payload <- [%{}, ["x"]] do
      render_hook(view, "bind", payload)
      assert has_element?(view, "#bind-form")
    end

    for payload <- [%{}, %{"id" => %{"x" => "y"}}, ["x"]] do
      render_hook(view, "unbind", payload)
      assert has_element?(view, "#flash-error", "That binding no longer exists.")
    end
  end

  @tag evidence: "D-39"
  test "a crafted id or role of any length is kept in the record only as far as an id would go",
       c do
    view = open(c.conn, c.administrator)
    long = String.duplicate("x", 100_000)

    render_hook(view, "unbind", %{"id" => long})

    render_hook(view, "bind", %{
      "binding" => %{
        "principal_id" => c.administrator.id,
        "role_key" => long,
        "scope" => "application:#{c.app}:#{c.staging.id}"
      }
    })

    unbind = Repo.one!(from e in Event, where: e.action == "role_binding.unbind")
    bind = Repo.one!(from e in Event, where: e.action == "role_binding.bind")

    assert {unbind.reason, unbind.details} == {"not_found", %{}}
    assert bind.reason == "unknown_role"
    assert bind.details["role"] == String.duplicate("x", 64)
  end

  @tag evidence: "D-47"
  test "removing one's own last binding that manages bindings leaves the page", c do
    other = person_fixture()
    bind_role(other, "ehos.administrator")
    [own] = Repo.all_by(RoleBinding, principal_id: c.administrator.id)
    view = open(c.conn, c.administrator)

    view |> element("#unbind-#{own.id}") |> render_click()

    assert_redirect(view, "/")

    # #340: the page lists again after the change, which is not a read anyone was refused.
    refute Repo.exists?(from e in Ehos.Audit.Event, where: e.action == "role_binding.read")
  end

  test "someone who manages no bindings is sent away", c do
    assert {:error, {:redirect, %{to: "/", flash: flash}}} =
             c.conn |> log_in_person(person_fixture()) |> live(~p"/bindings")

    assert flash["error"] =~ "ehos.role_binding.manage"
  end
end
