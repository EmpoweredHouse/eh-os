defmodule EhosWeb.BindingsLiveTest do
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding
  alias Ehos.Repo
  alias EhosWeb.ApplicationLive.Format

  @moduletag evidence: "D-31"

  setup %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator)
    staging = environment_fixture(%{name: "staging"})
    production = environment_fixture(%{name: "production"})
    admin = Scope.for_person(administrator)
    {:ok, _} = put_in_force(admin, version, staging)
    {:ok, _} = put_in_force(admin, version, production)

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

  defp open_principal(conn, person, principal) do
    {:ok, view, _html} = conn |> log_in_person(person) |> live(~p"/bindings/#{principal.id}")
    view
  end

  # The form, which the list opens in its place.
  defp open_form(conn, person) do
    {:ok, view, _html} = conn |> log_in_person(person) |> live(~p"/bindings?new")
    view
  end

  # #703: where first, then the roles that can be bound there: each role sent is one the form
  # lists for that place, never one added to the request.
  defp bind(view, principal, roles, scope) do
    place(view, principal, scope)
    for role <- roles, do: assert(has_element?(view, checkbox(role)), "#{role} is not offered")

    view
    |> form("#bind-form", binding: %{principal_id: principal.id, scope: scope, roles: roles})
    |> render_submit()
  end

  # The list opens the form in its place; choosing where lists the roles there.
  defp place(view, principal, scope) do
    if has_element?(view, "#new-binding"), do: view |> element("#new-binding") |> render_click()

    view
    |> form("#bind-form", binding: %{principal_id: principal.id, scope: scope})
    |> render_change()
  end

  defp checkbox(role), do: ~s(#binding-roles input[type=checkbox][value="#{role}"])

  defp staging(c), do: "application:#{c.app}:#{c.staging.id}"

  test "a platform role that another role of the principal includes is said to add nothing", c do
    grace = person_fixture()
    bind_role(grace, "ehos.application_administrator", {:application, c.app})
    log_reader = bind_role(grace, "ehos.log_reader", {:application, c.app, c.staging.id})
    member = bind_role(grace, "ehos.member")
    bind_role(grace, "ehos.platform_operator")

    view = open_principal(c.conn, c.administrator, grace)
    assert has_element?(view, "#bindings-#{log_reader.id}-included", "at the application")
    refute has_element?(view, "#bindings-#{member.id}-included")

    # Removing a covered role binding takes nothing away; removing the other one does.
    assert has_element?(view, ~s(#unbind-#{log_reader.id}[data-confirm*="still grants"]))
    assert has_element?(view, ~s(#unbind-#{member.id}[data-confirm*="They lose"]))

    # On the form, a role included where it would be bound is said so, and can still be chosen.
    {:ok, form, _html} =
      c.conn |> log_in_person(c.administrator) |> live(~p"/bindings/#{grace.id}?new")

    form |> form("#bind-form", binding: %{scope: staging(c)}) |> render_change()
    assert has_element?(form, "#binding-role-ehos\\.registrar-included")
    # The same role held at the whole platform includes it in staging too.
    assert has_element?(
             form,
             "#binding-role-ehos\\.platform_operator-included",
             "ehos.platform_operator at the whole platform"
           )

    refute has_element?(form, ~s(#binding-roles input[value="ehos.registrar"][disabled]))
  end

  test "a role held on one application does not cover a role on another", c do
    other = submit_manifest!(c.administrator, rename_manifest(manifest_fixture(), "elsewhere"))
    {:ok, _} = put_in_force(Scope.for_person(c.administrator), other, c.staging)
    grace = person_fixture()
    bind_role(grace, "ehos.application_administrator", {:application, c.app})

    elsewhere =
      bind_role(grace, "ehos.log_reader", {:application, other.application_id, c.staging.id})

    view = open_principal(c.conn, c.administrator, grace)
    refute has_element?(view, "#bindings-#{elsewhere.id}-included")
  end

  test "an administrator binds an application role in one environment, and sees it by its holder",
       c do
    grace = person_fixture()
    view = open(c.conn, c.administrator)

    bind(view, grace, ["office.accountant"], staging(c))

    assert_patch(view, ~p"/bindings")
    assert has_element?(view, "#principals-#{grace.id}", grace.email)
    assert has_element?(view, "#principals-#{grace.id}", "office (1 environment)")
    assert has_element?(view, ~s(#principals-#{grace.id}-open[href="/bindings/#{grace.id}"]))

    binding = Repo.get_by!(RoleBinding, principal_id: grace.id)
    view = open_principal(c.conn, c.administrator, grace)
    assert has_element?(view, "#principal-name", grace.email)
    assert has_element?(view, "#bindings-#{binding.id}-where", "office in staging")
    # Only theirs: the administrator's own binding is on the administrator's page.
    assert has_element?(view, "#principal-scopes-table > tr", "office.accountant")
    refute has_element?(view, "#principal-scopes", "the whole platform")
  end

  describe "a data role in a production environment (D-203)" do
    @describetag evidence: "D-203"

    setup c do
      live = environment_fixture(%{type: "production"})

      version =
        Repo.one!(
          from v in Ehos.Applications.ManifestVersion, where: v.application_id == ^c.app, limit: 1
        )

      {:ok, _} = put_in_force(Scope.for_person(c.administrator), version, live)
      %{live: live, live_scope: "application:#{c.app}:#{live.id}"}
    end

    test "asks for a duration, filled with the default, and a reason, and binds with both", c do
      grace = person_fixture()
      view = open_form(c.conn, c.administrator)
      place(view, grace, c.live_scope)
      refute has_element?(view, "#binding-ends")

      view
      |> form("#bind-form",
        binding: %{principal_id: grace.id, scope: c.live_scope, roles: ["ehos.data_reader"]}
      )
      |> render_change()

      assert has_element?(
               view,
               "#binding-ends select[name='binding[duration]'] option[selected][value='24']"
             )

      assert has_element?(view, "#binding-ends input[name='binding[reason]']")

      before = DateTime.utc_now() |> DateTime.truncate(:second)

      view
      |> form("#bind-form",
        binding: %{
          principal_id: grace.id,
          scope: c.live_scope,
          roles: ["ehos.data_reader"],
          duration: "4",
          reason: "Check the invoices of support ticket 4711"
        }
      )
      |> render_submit()

      assert_patch(view, ~p"/bindings")
      assert has_element?(view, "#flash-info", "You bound ehos.data_reader.")
      refute has_element?(view, "#flash-info", "You extended")

      assert %RoleBinding{reason: "Check the invoices of support ticket 4711", expires_at: ends} =
               Repo.get_by!(RoleBinding, principal_id: grace.id)

      assert DateTime.diff(ends, before) in 14_400..14_402
    end

    test "says under the reason that one is needed, and binds nothing", c do
      grace = person_fixture()
      view = open_form(c.conn, c.administrator)
      place(view, grace, c.live_scope)

      view
      |> form("#bind-form",
        binding: %{principal_id: grace.id, scope: c.live_scope, roles: ["ehos.data_reader"]}
      )
      |> render_change()

      view
      |> form("#bind-form",
        binding: %{
          principal_id: grace.id,
          scope: c.live_scope,
          roles: ["ehos.data_reader"],
          reason: ""
        }
      )
      |> render_submit()

      assert has_element?(view, "#binding_reason-errors", "Give a reason.")
      assert Repo.get_by(RoleBinding, principal_id: grace.id) == nil
    end

    test "is not asked for in an environment that is not production", c do
      grace = person_fixture()
      view = open_form(c.conn, c.administrator)
      place(view, grace, staging(c))

      view
      |> form("#bind-form",
        binding: %{principal_id: grace.id, scope: staging(c), roles: ["ehos.data_reader"]}
      )
      |> render_change()

      refute has_element?(view, "#binding-ends")

      view
      |> form("#bind-form",
        binding: %{principal_id: grace.id, scope: staging(c), roles: ["ehos.data_reader"]}
      )
      |> render_submit()

      assert %RoleBinding{reason: nil, expires_at: nil} =
               Repo.get_by!(RoleBinding, principal_id: grace.id)
    end

    test "refuses a duration that the form did not offer, under the duration", c do
      grace = person_fixture()
      view = open_form(c.conn, c.administrator)
      place(view, grace, c.live_scope)

      view
      |> form("#bind-form",
        binding: %{principal_id: grace.id, scope: c.live_scope, roles: ["ehos.data_reader"]}
      )
      |> render_change()

      # A crafted event: the select offers no such duration.
      render_submit(view, "bind", %{
        "binding" => %{
          "principal_id" => grace.id,
          "scope" => c.live_scope,
          "roles" => ["ehos.data_reader"],
          "duration" => "100000",
          "reason" => "Check the invoices of support ticket 4711"
        }
      })

      assert has_element?(view, "#binding_duration-errors", "The duration is not valid.")
      assert Repo.get_by(RoleBinding, principal_id: grace.id) == nil
    end

    test "lists the end and the reason, and leaves them out of a role binding that has none", c do
      grace = person_fixture()
      ends = DateTime.add(DateTime.utc_now(:second), 3_600)
      reader = live_binding(c, grace, "ehos.data_reader", ends)
      operator = bind_role(grace, "ehos.log_reader", {:application, c.app, c.live.id})

      view = open_principal(c.conn, c.administrator, grace)

      assert has_element?(view, "#binding-ends-#{reader.id}", "Ends #{Format.at(ends)}.")

      assert has_element?(
               view,
               "#binding-ends-#{reader.id} .binding-reason",
               "Reason: Check the invoices of support ticket 4711"
             )

      assert has_element?(view, "#extend-#{reader.id}")
      refute has_element?(view, "#binding-ends-#{operator.id}")
      refute has_element?(view, "#extend-#{operator.id}")
    end

    test "says that a role binding with no end opens no data, and one past its end grants nothing",
         c do
      grace = person_fixture()
      unended = live_binding(c, grace, "ehos.data_reader", nil)
      ended = live_binding(c, grace, "ehos.data_writer", DateTime.add(DateTime.utc_now(), -60))

      view = open_principal(c.conn, c.administrator, grace)

      assert has_element?(
               view,
               "#binding-ends-#{unended.id}",
               "It has no end, so it opens no data. Extend it to give it an end and a reason."
             )

      assert has_element?(view, "#binding-ends-#{ended.id}", "It grants nothing.")
      assert has_element?(view, "#extend-#{unended.id}")
    end

    test "offers no extension of a disabled person's role binding, and says who can", c do
      grace = person_fixture()
      unended = live_binding(c, grace, "ehos.data_reader", nil)
      {:ok, _} = Ehos.Accounts.disable_person(Scope.for_person(c.administrator), grace)

      view = open_principal(c.conn, c.administrator, grace)

      assert has_element?(
               view,
               "#binding-ends-#{unended.id}",
               "It has no end, so it opens no data. A person who manages role bindings here " <>
                 "can give it an end."
             )

      refute has_element?(view, "#extend-#{unended.id}")
    end

    test "keeps a held data role outside production, and another role in it, as bound", c do
      grace = person_fixture()
      bind_role(grace, "ehos.data_reader", {:application, c.app, c.staging.id})
      bind_role(grace, "ehos.log_reader", {:application, c.app, c.live.id})
      view = open_principal(c.conn, c.administrator, grace)

      place(view, grace, staging(c))
      assert has_element?(view, checkbox("ehos.data_reader") <> "[disabled]")
      refute has_element?(view, "[id='binding-role-ehos.data_reader-extends']")

      place(view, grace, c.live_scope)
      assert has_element?(view, checkbox("ehos.log_reader") <> "[disabled]")
      assert has_element?(view, checkbox("ehos.data_reader") <> ":not([disabled])")
    end

    test "extends a role binding from the list with a new duration and reason", c do
      grace = person_fixture()
      reader = live_binding(c, grace, "ehos.data_reader", DateTime.add(DateTime.utc_now(), 600))
      view = open_principal(c.conn, c.administrator, grace)

      view |> element("#extend-#{reader.id}") |> render_click()

      assert_patch(
        view,
        ~p"/bindings/#{grace.id}?#{[new: "", scope: c.live_scope, role: "ehos.data_reader"]}"
      )

      assert has_element?(view, "#{checkbox("ehos.data_reader")}[checked]:not([disabled])")
      assert has_element?(view, "[id='binding-role-ehos.data_reader-extends']")
      assert has_element?(view, "#binding-ends input[name='binding[reason]']")

      before = DateTime.utc_now(:second)

      html =
        view
        |> form("#bind-form",
          binding: %{
            scope: c.live_scope,
            roles: ["ehos.data_reader"],
            duration: "8",
            reason: "Close support ticket 4711 after the refund"
          }
        )
        |> render_submit()

      %RoleBinding{expires_at: ends} = extended = Repo.get!(RoleBinding, reader.id)
      assert extended.reason == "Close support ticket 4711 after the refund"
      assert DateTime.diff(ends, before) in 28_800..28_802
      assert html =~ "You extended the role binding ehos.data_reader. It ends #{Format.at(ends)}."
      assert_patch(view, ~p"/bindings/#{grace.id}")
    end

    test "says that it extended a role binding past its end that EHOS has not removed yet", c do
      grace = person_fixture()
      ended = live_binding(c, grace, "ehos.data_reader", DateTime.add(DateTime.utc_now(), -60))
      view = open_principal(c.conn, c.administrator, grace)

      view |> element("#extend-#{ended.id}") |> render_click()

      html =
        view
        |> form("#bind-form",
          binding: %{
            scope: c.live_scope,
            roles: ["ehos.data_reader"],
            duration: "1",
            reason: "Close support ticket 4711 after the refund"
          }
        )
        |> render_submit()

      # The same row, given a new end: the role binding was extended, not made.
      %RoleBinding{expires_at: ends} = Repo.get!(RoleBinding, ended.id)
      assert html =~ "You extended the role binding ehos.data_reader. It ends #{Format.at(ends)}."
      refute html =~ "You bound"
    end

    test "opens the form with nothing chosen for a place the binder does not manage", c do
      grace = person_fixture()
      reader = live_binding(c, grace, "ehos.data_reader", DateTime.add(DateTime.utc_now(), 600))
      operator = person_fixture()
      bind_role(operator, "ehos.application_administrator", {:application, c.app, c.staging.id})

      {:ok, view, _html} =
        c.conn
        |> log_in_person(operator)
        |> live(~p"/bindings/#{grace.id}?#{[new: "", scope: c.live_scope, role: reader.role]}")

      refute has_element?(view, "#{checkbox("ehos.data_reader")}[checked]")
      refute has_element?(view, "#binding_scope option[selected]")
      refute has_element?(view, "#binding-ends")
    end
  end

  # D-203: a data role's role binding in the production environment `c.live`, as step 1 makes it.
  defp live_binding(c, principal, role, expires_at) do
    Repo.insert!(%RoleBinding{
      principal_id: principal.id,
      role: role,
      application_id: c.app,
      environment_id: c.live.id,
      expires_at: expires_at && DateTime.truncate(expires_at, :second),
      reason: if(expires_at, do: "Check the invoices of support ticket 4711")
    })
  end

  # #703: several roles in one place, each its own binding, decided and recorded as one is.
  test "binds several roles in one place at once, each its own binding", c do
    grace = person_fixture()
    view = open_principal(c.conn, c.administrator, grace)
    view |> element("#new-binding") |> render_click()
    assert_patch(view, ~p"/bindings/#{grace.id}?new")

    html = bind(view, grace, ["ehos.platform_operator", "ehos.people_reader"], "platform")

    assert html =~ "You bound ehos.platform_operator, ehos.people_reader."
    assert_patch(view, ~p"/bindings/#{grace.id}")

    assert ["ehos.people_reader", "ehos.platform_operator"] ==
             Repo.all(
               from b in RoleBinding,
                 where: b.principal_id == ^grace.id,
                 order_by: b.role,
                 select: b.role
             )

    assert Repo.aggregate(from(e in Event, where: e.action == "role_binding.bind"), :count) == 2
    assert has_element?(view, "#principal-scopes", "the whole platform")
  end

  test "a role refused among several is said by role, and stays chosen", c do
    app_admin = person_fixture()
    bind_role(app_admin, "ehos.application_administrator", {:application, c.app})
    grace = person_fixture()
    view = open_form(c.conn, app_admin)
    place(view, grace, staging(c))

    render_submit(view, "bind", %{
      "binding" => %{
        "principal_id" => grace.id,
        "scope" => staging(c),
        "roles" => ["office.accountant", "ehos.administrator"]
      }
    })

    assert has_element?(view, "#flash-info", "You bound office.accountant.")
    assert has_element?(view, "#binding_roles-errors", "You cannot bind ehos.administrator there")
    assert Repo.get_by(RoleBinding, principal_id: grace.id, role: "office.accountant")
    refute Repo.get_by(RoleBinding, principal_id: grace.id, role: "ehos.administrator")
    assert has_element?(view, "#bind-form")
  end

  test "a role refused that is offered there stays chosen, and why is said", c do
    owner = person_fixture()
    bind_role(owner, "ehos.log_reader", {:application, c.app, c.staging.id})
    {:ok, agent} = Ehos.Agents.create_agent(Scope.for_person(owner), "month-closer")
    view = open_form(c.conn, c.administrator)

    # FM-18: its owner holds the one, not the other.
    view
    |> form("#bind-form", binding: %{principal_id: agent.id, scope: staging(c)})
    |> render_change()

    view
    |> form("#bind-form",
      binding: %{
        principal_id: agent.id,
        scope: staging(c),
        roles: ["office.accountant", "ehos.log_reader"]
      }
    )
    |> render_submit()

    assert has_element?(view, "#flash-info", "You bound ehos.log_reader.")

    assert has_element?(
             view,
             "#binding_roles-errors",
             "more than the owner of the agent holds there"
           )

    assert has_element?(view, checkbox("office.accountant") <> "[checked]")
    assert has_element?(view, checkbox("ehos.log_reader") <> "[disabled]")
  end

  describe "choosing where, then the roles (#703)" do
    test "lists the roles there grouped, each with its title and what it grants", c do
      view = open_form(c.conn, c.administrator)
      refute has_element?(view, "#binding-roles")
      assert has_element?(view, "#binding-roles-later")

      place(view, c.administrator, staging(c))

      assert has_element?(view, "#binding-roles h3", "Platform")
      assert has_element?(view, "#binding-roles h3", "office")

      # The title is the role's label from the contract; the subtitle, its name and what it grants.
      assert has_element?(view, "#binding-role-office\\.accountant", "office.accountant — ")
    end

    test "an application role is offered only where its version is in force", c do
      view = open_form(c.conn, c.administrator)

      places =
        view
        |> render()
        |> LazyHTML.from_document()
        |> LazyHTML.query("#binding_scope option[value]")
        |> Enum.map(&(&1 |> LazyHTML.attribute("value") |> List.first()))

      assert staging(c) in places
      assert "application:#{c.app}:#{c.production.id}" in places

      place(view, c.administrator, "platform")
      refute has_element?(view, checkbox("office.accountant"))
      place(view, c.administrator, staging(c))
      assert has_element?(view, checkbox("office.accountant"))
    end

    test "a role two versions describe differently is listed in each place as it is there", c do
      document =
        manifest_fixture()
        |> Map.update!("roles", fn roles ->
          Enum.map(roles, fn
            %{"name" => "office.accountant"} = role -> %{role | "label" => "Główna księgowa"}
            role -> role
          end)
        end)

      version = submit_manifest!(c.administrator, document)
      admin = Scope.for_person(c.administrator)
      production = Repo.get!(Ehos.Environments.Environment, c.production.id)
      {:ok, _} = put_in_force(admin, version, production)

      view = open_form(c.conn, c.administrator)
      place(view, c.administrator, "application:#{c.app}:#{c.production.id}")
      assert has_element?(view, "#binding-roles", "Główna księgowa (office in production)")
      refute has_element?(view, "#binding-roles", "(office in staging)")
    end

    test "a role chosen and then no longer offered there is chosen no more", c do
      grace = person_fixture()
      view = open_form(c.conn, c.administrator)
      place(view, grace, staging(c))

      view
      |> form("#bind-form",
        binding: %{principal_id: grace.id, scope: staging(c), roles: ["office.accountant"]}
      )
      |> render_change()

      assert has_element?(view, checkbox("office.accountant") <> "[checked]")

      # Chosen where it cannot be bound, it is dropped, not sent.
      view
      |> element("#bind-form")
      |> render_change(%{
        binding: %{
          principal_id: grace.id,
          scope: "platform",
          roles: ["office.accountant", "ehos.people_reader"]
        }
      })

      refute has_element?(view, checkbox("office.accountant"))
      assert has_element?(view, "#bind-button", "Bind 1 role")
    end

    test "a key the page did not offer is decided as its role, without the suffix of a description",
         c do
      grace = person_fixture()
      view = open_form(c.conn, c.administrator)

      render_hook(view, "bind", %{
        "binding" => %{
          "principal_id" => grace.id,
          "roles" => ["office.accountant~9"],
          "scope" => staging(c)
        }
      })

      assert %RoleBinding{role: "office.accountant"} =
               Repo.get_by!(RoleBinding, principal_id: grace.id)
    end

    @tag evidence: "D-105"
    test "the process owner is offered only where it approves, never in staging", c do
      live = environment_fixture(%{type: "production"})
      view = open_form(c.conn, c.administrator)

      place(view, c.administrator, staging(c))
      refute has_element?(view, checkbox("ehos.process_owner"))
      place(view, c.administrator, "platform")
      assert has_element?(view, checkbox("ehos.process_owner"))
      assert has_element?(view, "#binding_scope option", "office in #{live.name}")
    end

    test "a form sent with no role says so, and records nothing", c do
      grace = person_fixture()
      view = open_form(c.conn, c.administrator)
      before = Repo.aggregate(Event, :count)

      html =
        view
        |> form("#bind-form", binding: %{principal_id: grace.id, scope: "platform"})
        |> render_submit()

      assert html =~ "Choose at least 1 role."
      assert Repo.aggregate(Event, :count) == before
    end

    test "the roles chosen come back with a form recovered after a reconnect", c do
      view = open_form(c.conn, c.administrator)

      view
      |> form("#bind-form")
      |> render_change(%{
        "binding" => %{"scope" => "platform", "roles" => ["ehos.people_reader"]}
      })

      assert has_element?(view, checkbox("ehos.people_reader") <> "[checked]")
    end

    test "the person chosen stays chosen when where is", c do
      grace = person_fixture()
      view = open_form(c.conn, c.administrator)
      place(view, grace, staging(c))

      assert has_element?(view, ~s(#binding_principal_id option[selected][value="#{grace.id}"]))
    end
  end

  # #177: what binding an application role grants, before it is bound.
  test "the application roles in force are shown with what each grants", c do
    view = open(c.conn, c.administrator)

    role = ~s(#application-roles .role[data-role="office.accountant"])
    assert has_element?(view, "#application-roles", "office in staging")
    assert has_element?(view, "#application-roles", "office in production")
    assert has_element?(view, role)

    assert has_element?(
             view,
             ~s(#application-roles [data-capability="office.retrigger_verification"]),
             "Ponowienie weryfikacji rejestrowej"
           )
  end

  test "an application administrator is not offered ehos.administrator, and binding it is refused",
       c do
    app_admin = person_fixture()
    bind_role(app_admin, "ehos.application_administrator", {:application, c.app})
    view = open_form(c.conn, app_admin)

    # FM-17: they hold less than it grants anywhere they manage, so no place lists it.
    place(view, app_admin, "application:#{c.app}")
    refute has_element?(view, checkbox("ehos.administrator"))

    render_hook(view, "bind", %{
      "binding" => %{
        "principal_id" => app_admin.id,
        "roles" => ["ehos.administrator"],
        "scope" => "application:#{c.app}"
      }
    })

    assert has_element?(view, "#binding_roles-errors", "You cannot bind ehos.administrator there")
    refute Repo.get_by(RoleBinding, principal_id: app_admin.id, role: "ehos.administrator")
  end

  test "a scope the binder was not offered is refused", c do
    staging_admin = person_fixture()

    bind_role(
      staging_admin,
      "ehos.application_administrator",
      {:application, c.app, c.staging.id}
    )

    grace = person_fixture()
    view = open_form(c.conn, staging_admin)
    place(view, grace, staging(c))
    assert has_element?(view, checkbox("office.accountant"))

    refute has_element?(
             view,
             "#bind-form option[value='application:#{c.app}:#{c.production.id}']"
           )

    html =
      render_submit(view, "bind", %{
        "binding" => %{
          "principal_id" => grace.id,
          "roles" => ["office.accountant"],
          "scope" => "application:#{c.app}:#{c.production.id}"
        }
      })

    assert html =~ "grants ehos.role_binding.manage at that place"
    refute Repo.get_by(RoleBinding, principal_id: grace.id)
  end

  test "an administrator of one environment sees only the bindings there", c do
    grace = person_fixture()
    in_staging = bind_role(grace, "office.accountant", {:application, c.app, c.staging.id})

    in_production =
      bind_role(grace, "office.accountant", {:application, c.app, c.production.id})

    staging_admin = person_fixture()

    bind_role(
      staging_admin,
      "ehos.application_administrator",
      {:application, c.app, c.staging.id}
    )

    view = open(c.conn, staging_admin)
    assert has_element?(view, "#principals-#{grace.id}", "office (1 environment)")

    view = open_principal(c.conn, staging_admin, grace)
    assert has_element?(view, "#bindings-#{in_staging.id}")
    refute has_element?(view, "#bindings-#{in_production.id}")
  end

  test "unbinding removes the row, and the last administrator is kept", c do
    grace = person_fixture()
    binding = bind_role(grace, "office.accountant", {:application, c.app, c.staging.id})
    [own] = Repo.all_by(RoleBinding, principal_id: c.administrator.id)
    view = open_principal(c.conn, c.administrator, grace)

    view |> element("#unbind-#{binding.id}") |> render_click()
    refute has_element?(view, "#bindings-#{binding.id}")
    assert has_element?(view, "#principal-scopes-empty")

    view = open_principal(c.conn, c.administrator, c.administrator)
    html = view |> element("#unbind-#{own.id}") |> render_click()
    assert html =~ "last administrator"
    assert has_element?(view, "#bindings-#{own.id}")
  end

  @tag evidence: "D-32"
  test "a binding whose role the version in force no longer has is marked", c do
    grace = person_fixture()
    binding = bind_role(grace, "office.accountant", {:application, c.app, c.staging.id})

    renamed = put_in(manifest_fixture(), ["roles", Access.at(0), "name"], "office.bookkeeper")
    version = submit_manifest!(c.administrator, renamed)
    {:ok, _} = put_in_force(Scope.for_person(c.administrator), version, c.staging)

    view = open_principal(c.conn, c.administrator, grace)

    assert has_element?(view, "#bindings-#{binding.id} .role-gone")
  end

  @tag evidence: "D-47"
  test "an agent's binding its owner no longer covers is marked", c do
    owner = person_fixture()
    owners = bind_role(owner, "office.accountant", {:application, c.app, c.staging.id})
    {:ok, agent} = Ehos.Agents.create_agent(Scope.for_person(owner), "month-closer")
    agents = bind_role(agent, "office.accountant", {:application, c.app, c.staging.id})

    refute has_element?(
             open_principal(c.conn, c.administrator, agent),
             "#bindings-#{agents.id} .beyond-owner"
           )

    view = open_principal(c.conn, c.administrator, owner)
    view |> element("#unbind-#{owners.id}") |> render_click()

    assert has_element?(
             open_principal(c.conn, c.administrator, agent),
             "#bindings-#{agents.id} .beyond-owner"
           )
  end

  @tag evidence: "D-47"
  test "a binder who cannot invite is not told whether a link ended", c do
    manager = person_fixture()
    bind_role(manager, "ehos.application_administrator", {:application, c.app})
    invited = unconfirmed_person_fixture()
    {:ok, _person, _token} = Ehos.Accounts.invite_person(invited.email)
    view = open(c.conn, manager)

    html = bind(view, invited, ["office.accountant"], staging(c))

    assert html =~ "You bound office.accountant."
    refute html =~ "sign-in link"
  end

  # D-223: the form opens under the head of the card, and the list stays.
  test "the form is left with Cancel, and the list is still there", c do
    view = open_form(c.conn, c.administrator)
    assert has_element?(view, "#principals #bind-form")
    assert has_element?(view, "#principals-#{c.administrator.id}")

    view |> element("#back-to-bindings") |> render_click()

    assert_patch(view, ~p"/bindings")
    refute has_element?(view, "#bind-form")
    assert has_element?(view, "#principals-#{c.administrator.id}")
  end

  describe "the page of a person or an agent (D-223)" do
    @describetag evidence: "D-223"

    test "a person's page has People in its path, their roles, and their name and sign-in", c do
      grace = person_fixture()
      binding = bind_role(grace, "office.accountant", {:application, c.app, c.staging.id})

      view = open_principal(c.conn, c.administrator, grace)

      assert has_element?(view, ~s(#object-path a[href="/people"]), "People")
      assert has_element?(view, "#object-header h1", grace.email)
      assert has_element?(view, ~s(#person-sign-in[href="/people?edit=#{grace.id}"]))
      assert has_element?(view, "#principal-scopes #new-binding", "Give a role")
      assert has_element?(view, "#bindings-#{binding.id}", "office.accountant")
      assert has_element?(view, "#unbind-#{binding.id}")
    end

    test "a person who reads no people goes back to the role bindings, with no name and sign-in",
         c do
      developer = person_fixture()
      bind_role(developer, "ehos.application_administrator", {:application, c.app})
      grace = person_fixture()
      bind_role(grace, "office.accountant", {:application, c.app, c.staging.id})

      view = open_principal(c.conn, developer, grace)

      assert has_element?(view, "#principal-scopes")
      assert has_element?(view, ~s(#object-path a[href="/bindings"]), "Role bindings")
      refute has_element?(view, ~s(#object-path a[href="/people"]))
      refute has_element?(view, "#person-sign-in")
    end

    # #2374: the name only for a reader of People; the email for anyone else.
    test "a person's page is titled with their name for a reader of People", c do
      grace = person_fixture()
      {:ok, grace} = Ehos.Accounts.rename_person(Scope.for_person(grace), grace, "Grace Hopper")
      bind_role(grace, "office.accountant", {:application, c.app, c.staging.id})

      view = open_principal(c.conn, c.administrator, grace)

      assert has_element?(view, "#object-header h1", "Grace Hopper")
      assert has_element?(view, "#principal-name", grace.email)
      assert page_title(view) =~ "Grace Hopper"

      developer = person_fixture()
      bind_role(developer, "ehos.application_administrator", {:application, c.app})
      view = open_principal(c.conn, developer, grace)

      assert has_element?(view, "#object-header h1", grace.email)
      refute has_element?(view, "#object-header h1", "Grace Hopper")
      refute has_element?(view, "div", "Grace Hopper")
      refute page_title(view) =~ "Grace Hopper"
      # Not asked, so their visit records no refused read of a person.
      assert Repo.all(from e in Event, where: e.action == "person.read") == []
    end

    test "a reader of People who only binds roles in an application sees the name too", c do
      grace = person_fixture()
      {:ok, grace} = Ehos.Accounts.rename_person(Scope.for_person(grace), grace, "Grace Hopper")
      bind_role(grace, "office.accountant", {:application, c.app, c.staging.id})
      reader = person_fixture()
      bind_role(reader, "ehos.people_reader")
      bind_role(reader, "ehos.application_administrator", {:application, c.app})

      view = open_principal(c.conn, reader, grace)

      assert has_element?(view, "#object-header h1", "Grace Hopper")
      assert has_element?(view, ~s(#object-path a[href="/people"]), "People")
    end

    test "an agent's page, which People does not list, has the role bindings in its path", c do
      owner = person_fixture()
      {:ok, agent} = Ehos.Agents.create_agent(Scope.for_person(owner), "month-closer")
      bind_role(agent, "office.accountant", {:application, c.app, c.staging.id})

      view = open_principal(c.conn, c.administrator, agent)

      assert has_element?(view, ~s(#object-path a[href="/bindings"]), "Role bindings")
      assert has_element?(view, "#principal-name", "An agent")
      assert has_element?(view, "#object-header h1", owner.email)
      refute has_element?(view, "#person-sign-in")
    end

    # #2368: the person's GitHub accounts, for a people manager only.
    @tag evidence: "D-222"
    test "a people manager sees the GitHub accounts a person linked, a binder does not", c do
      grace = person_fixture()
      bind_role(grace, "office.accountant", {:application, c.app, c.staging.id})
      account = github_account!(grace, "grace-gh")

      view = open_principal(c.conn, c.administrator, grace)

      assert has_element?(view, "#person-github-#{account.id}", "grace-gh")

      developer = person_fixture()
      bind_role(developer, "ehos.application_administrator", {:application, c.app})
      view = open_principal(c.conn, developer, grace)

      assert has_element?(view, "#principal-scopes")
      refute has_element?(view, "#person-github")
    end

    @tag evidence: "D-222"
    test "the GitHub accounts go once the viewer no longer manages people", c do
      grace = person_fixture()
      bind_role(grace, "office.accountant", {:application, c.app, c.staging.id})
      github_account!(grace, "grace-gh")
      viewer = person_fixture()
      administrator = bind_role(viewer, "ehos.administrator")
      bind_role(viewer, "ehos.application_administrator", {:application, c.app})

      view = open_principal(c.conn, viewer, grace)
      assert has_element?(view, "#person-github")

      Repo.delete!(administrator)
      render_patch(view, ~p"/bindings/#{grace.id}")

      assert has_element?(view, "#principal-scopes")
      refute has_element?(view, "#person-github")
    end

    @tag evidence: "D-222"
    test "an agent's page has no GitHub accounts", c do
      owner = person_fixture()
      {:ok, agent} = Ehos.Agents.create_agent(Scope.for_person(owner), "month-closer")
      bind_role(agent, "office.accountant", {:application, c.app, c.staging.id})

      view = open_principal(c.conn, c.administrator, agent)

      assert has_element?(view, "#principal-scopes")
      refute has_element?(view, "#person-github")
    end

    test "says why the list of roles is empty", c do
      grace = person_fixture()

      view = open_principal(c.conn, c.administrator, grace)

      assert has_element?(view, "#principal-scopes-empty", "They hold no role")
    end

    test "past 8 people and agents the list has a search, which narrows it by name", c do
      people = for _n <- 1..9, do: person_fixture()

      for person <- people,
          do: bind_role(person, "office.accountant", {:application, c.app, c.staging.id})

      view = open(c.conn, c.administrator)
      [target | _] = people

      view |> element("#principals-search") |> render_change(%{query: target.email})

      assert has_element?(view, "#principals-#{target.id}")
      refute has_element?(view, "#principals-#{c.administrator.id}")
    end
  end

  test "a crafted bind or unbind event is refused, not a crash", c do
    view = open_form(c.conn, c.administrator)

    render_hook(view, "bind", %{
      "binding" => %{"principal_id" => %{"x" => "y"}, "roles" => %{}, "scope" => ["a"]}
    })

    # A role that is not text is no role: nothing is asked for, and nothing recorded.
    assert has_element?(view, "#binding_roles-errors", "Choose at least 1 role.")

    render_hook(view, "bind", %{
      "binding" => %{
        "principal_id" => %{"x" => "y"},
        "roles" => ["ehos.people_reader", %{"x" => "y"}],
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
      assert has_element?(view, "#flash-error", "That role binding no longer exists.")
    end
  end

  @tag evidence: "D-39"
  test "a crafted id or role of any length is kept in the record only as far as an id would go",
       c do
    view = open_form(c.conn, c.administrator)
    long = String.duplicate("x", 100_000)

    render_hook(view, "unbind", %{"id" => long})

    render_hook(view, "bind", %{
      "binding" => %{
        "principal_id" => c.administrator.id,
        "roles" => [long],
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
    view = open_principal(c.conn, c.administrator, c.administrator)

    view |> element("#unbind-#{own.id}") |> render_click()

    assert_redirect(view, "/")

    # #340: the page lists again after the change, which is not a read anyone was refused.
    refute Repo.exists?(from e in Ehos.Audit.Event, where: e.action == "role_binding.read")
  end

  test "an address that names no one goes back to the principals", c do
    for id <- [Ecto.UUID.generate(), "not-an-id"] do
      assert {:error, {:live_redirect, %{to: "/bindings", flash: flash}}} =
               c.conn |> log_in_person(c.administrator) |> live(~p"/bindings/#{id}")

      assert flash["error"] =~ "no such person or agent"
    end
  end

  test "lists each principal with how many roles they hold, and where", c do
    grace = person_fixture()
    bind_role(grace, "ehos.people_reader")
    bind_role(grace, "office.accountant", {:application, c.app, c.staging.id})
    bind_role(grace, "office.accountant", {:application, c.app, c.production.id})

    view = open(c.conn, c.administrator)

    assert has_element?(view, "#principals-#{grace.id}", "3")

    assert has_element?(
             view,
             "#principals-#{grace.id}",
             "the whole platform, office (2 environments)"
           )

    assert has_element?(view, ~s(#principals-#{grace.id} a[href="/bindings/#{grace.id}"]))
  end

  test "an application held at the application and in an environment says both", c do
    grace = person_fixture()
    bind_role(grace, "ehos.log_reader", {:application, c.app})
    bind_role(grace, "office.accountant", {:application, c.app, c.staging.id})

    view = open(c.conn, c.administrator)
    assert has_element?(view, "#principals-#{grace.id}", "office (application, 1 environment)")
  end

  # The review of #703: someone the form does not offer, a disabled person here, is shown for the
  # roles they hold, and bound none.
  test "a disabled person is shown for what they hold, with no form", c do
    grace = person_fixture()
    binding = bind_role(grace, "office.accountant", {:application, c.app, c.staging.id})
    {:ok, _} = Ehos.Accounts.disable_person(Scope.for_person(c.administrator), grace)

    view = open(c.conn, c.administrator)

    {_html, read} =
      Ehos.Queries.made_by(view.pid, fn -> render_patch(view, ~p"/bindings/#{grace.id}") end)

    # #715: their bindings are read once, to know whom the page shows, and listed from there. Each
    # listing reads the versions in force once for bindings in an environment, which this one is.
    assert Enum.count(read, &(&1 == "versions_in_force")) == 1
    assert has_element?(view, "#bindings-#{binding.id}")
    refute has_element?(view, "#new-binding")

    render_patch(view, ~p"/bindings/#{grace.id}?new")
    assert_patch(view, ~p"/bindings/#{grace.id}")
    refute has_element?(view, "#bind-form")

    # Holding nothing where the viewer manages bindings, they are no one to them.
    Repo.delete!(binding)

    assert {:error, {:live_redirect, %{to: "/bindings"}}} =
             c.conn |> log_in_person(c.administrator) |> live(~p"/bindings/#{grace.id}")
  end

  # #726: an agent whose owner is disabled holds nothing either, and is not offered.
  test "an agent of a disabled owner is not offered, nor bound its own page's form", c do
    owner = person_fixture()
    {:ok, agent} = Ehos.Agents.create_agent(Scope.for_person(owner), "month-closer")

    view = open_form(c.conn, c.administrator)
    assert has_element?(view, ~s(#binding_principal_id option[value="#{agent.id}"]))

    {:ok, _} = Ehos.Accounts.disable_person(Scope.for_person(c.administrator), owner)

    view = open_form(c.conn, c.administrator)
    refute has_element?(view, ~s(#binding_principal_id option[value="#{agent.id}"]))

    assert {:error, {:live_redirect, %{to: "/bindings"}}} =
             c.conn |> log_in_person(c.administrator) |> live(~p"/bindings/#{agent.id}?new")
  end

  test "a role they hold there already is shown bound, not offered", c do
    grace = person_fixture()
    bind_role(grace, "office.accountant", {:application, c.app, c.staging.id})

    {:ok, view, _html} =
      c.conn |> log_in_person(c.administrator) |> live(~p"/bindings/#{grace.id}?new")

    view |> form("#bind-form", binding: %{scope: staging(c)}) |> render_change()

    assert has_element?(view, checkbox("office.accountant") <> "[disabled]")
    assert has_element?(view, "#binding-role-office\\.accountant", "bound already")
    refute has_element?(view, checkbox("ehos.log_reader") <> "[disabled]")
  end

  test "a form's event on a principal's page without the form changes nothing", c do
    grace = person_fixture()

    # Left after the form was open, the page still holds what the form offered.
    {:ok, view, _html} =
      c.conn |> log_in_person(c.administrator) |> live(~p"/bindings/#{grace.id}?new")

    view |> element("#back-to-bindings") |> render_click()

    render_hook(view, "bind", %{
      "binding" => %{
        "principal_id" => grace.id,
        "scope" => "platform",
        "roles" => ["ehos.log_reader"]
      }
    })

    refute Repo.get_by(RoleBinding, principal_id: grace.id)

    view = open_principal(c.conn, c.administrator, c.administrator)

    render_hook(view, "draft", %{"binding" => %{"scope" => "platform"}})

    render_hook(view, "bind", %{
      "binding" => %{
        "principal_id" => c.administrator.id,
        "scope" => "platform",
        "roles" => ["ehos.log_reader"]
      }
    })

    assert has_element?(view, "#principal-name")
    refute Repo.get_by(RoleBinding, principal_id: c.administrator.id, role: "ehos.log_reader")
  end

  test "the list's form shows what the person chosen holds there as bound", c do
    grace = person_fixture()
    bind_role(grace, "office.accountant", {:application, c.app, c.staging.id})
    view = open_form(c.conn, c.administrator)

    place(view, grace, staging(c))

    assert has_element?(view, checkbox("office.accountant") <> "[disabled]")
  end

  test "a refusal about the request is decided once, not for every role", c do
    grace = person_fixture()
    view = open_form(c.conn, c.administrator)
    before = Repo.aggregate(from(e in Event, where: e.action == "role_binding.bind"), :count)

    render_hook(view, "bind", %{
      "binding" => %{
        "principal_id" => Ecto.UUID.generate(),
        "scope" => staging(c),
        "roles" => ["office.accountant", "ehos.log_reader"]
      }
    })

    assert has_element?(view, "#binding_principal_id-errors", "Choose a person or an agent.")

    assert Repo.aggregate(from(e in Event, where: e.action == "role_binding.bind"), :count) ==
             before + 1

    refute Repo.get_by(RoleBinding, principal_id: grace.id)
  end

  test "more roles than the place offers are refused before any is decided", c do
    view = open_form(c.conn, c.administrator)
    before = Repo.aggregate(Event, :count)

    render_hook(view, "bind", %{
      "binding" => %{
        "principal_id" => c.administrator.id,
        "scope" => "platform",
        "roles" => Enum.map(1..50, &"ehos.nothing_#{&1}")
      }
    })

    assert has_element?(
             view,
             "#binding_roles-errors",
             "The form sent more roles than that place has"
           )

    assert Repo.aggregate(Event, :count) == before
  end

  test "someone who manages no bindings is sent away", c do
    assert {:error, {:redirect, %{to: "/", flash: flash}}} =
             c.conn |> log_in_person(person_fixture()) |> live(~p"/bindings")

    assert flash["error"] =~ "ehos.role_binding.manage"
  end

  defp github_account!(person, login) do
    Repo.insert!(%Ehos.DeploymentIdentities.GitHubAccount{
      person_id: person.id,
      github_id: System.unique_integer([:positive]),
      login: login,
      linked_at: DateTime.utc_now(:second),
      proof: :github_sign_in
    })
  end
end
