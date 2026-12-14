defmodule EhosWeb.ApplicationServiceEntriesLiveTest do
  # D-188, D-190 (#1784): the console sets and removes a utility service's entries on the service's
  # page, for whoever may deploy it; lets the application's side agree, withdraw and remove on
  # Approvals; lists an application's entries read-only on its page; marks a copy in its preview;
  # and counts the entries on the template's page. Not async: `Ehos.ServiceCopiesFixtures` makes
  # ephemeral environments.
  use EhosWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.OpenBao
  import Ehos.ServiceCopiesFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Deployments
  alias Ehos.Environments.TemplateServiceEntry
  alias Ehos.Repo
  alias Ehos.TemplateEntries
  alias EhosWeb.TemplateServiceEntryController

  import Ecto.Query, only: [where: 2]
  import Ehos.ClusterMocks

  # An environment's page reads its state from the cluster when it opens.
  setup do: mock_environment_status_not_found()

  @moduletag evidence: "D-188"

  @image "ghcr.io/acme/office@sha256:" <> String.duplicate("b", 64)
  @hosts [%{"host" => "api.office.example.org", "port" => 443}]

  setup %{conn: conn} do
    stub_openbao()
    c = service_copies()
    service = service_in_production(c, @hosts)
    caller = caller(c)

    deployer = person_fixture()
    bind_role(deployer, "ehos.application_administrator", {:application, service.id})

    owner = person_fixture()
    bind_role(owner, "ehos.process_owner", {:application, caller.id})

    Map.merge(c, %{
      conn: conn,
      service_app: service,
      caller_app: caller,
      deployer: deployer,
      owner: owner
    })
  end

  defp entry_set(c) do
    {:ok, _listed} =
      TemplateEntries.set_service_entry(
        Scope.for_person(c.deployer),
        c.caller,
        c.template.name,
        c.service,
        c.production.name
      )

    :ok
  end

  defp templates_tab(c, person, application),
    do:
      live(
        log_in_person(c.conn, person),
        ~p"/applications/#{application}/previews"
      )

  defp render_text(element),
    do: element |> render() |> LazyHTML.from_fragment() |> LazyHTML.text() |> String.trim()

  defp entry_id, do: Repo.one!(TemplateServiceEntry).id

  defp agree(c),
    do:
      TemplateEntries.agree_service_entry(
        Scope.for_person(c.owner),
        c.caller,
        c.template.name,
        c.service,
        [
          "api.office.example.org:443"
        ]
      )

  defp approvals(c, person), do: live(log_in_person(c.conn, person), ~p"/promotions")

  # Another utility service, registered and deployed nowhere.
  defp service_app_fixture(c) do
    name = "other-#{System.unique_integer([:positive])}"

    {:ok, _version, _created} =
      Ehos.Applications.submit_manifest(c.admin, service_manifest(name, []))

    Ehos.Applications.get_application_by_name(name)
  end

  describe "the utility service's page" do
    test "lets whoever may deploy it add and remove an entry", c do
      {:ok, view, _html} = templates_tab(c, c.deployer, c.service)
      assert has_element?(view, "#service-entries-empty", "No service entries name")

      view
      |> form("#service-entry-form",
        service_entry: %{
          template: c.template.name,
          application: c.caller,
          source: c.production.name
        }
      )
      |> render_submit()

      assert has_element?(view, "#flash-info", "You added the service entry #{c.service}")
      row = "#service-entry-#{entry_id()}"
      assert has_element?(view, row, "api.office.example.org:443")
      assert has_element?(view, row, "waits")

      button = "#remove-service-entry-#{entry_id()}"
      assert has_element?(view, "#{button}[data-confirm*='withdraws the copy there']")
      view |> element(button) |> render_click()

      assert has_element?(view, "#flash-info", "You removed the service entry #{c.service}")
      refute has_element?(view, row)
      assert Repo.aggregate(TemplateServiceEntry, :count) == 0
    end

    test "says why an entry is refused, and keeps what the form held", c do
      {:ok, view, _html} = templates_tab(c, c.deployer, c.service)
      # The form opens from the head of the card.
      assert has_element?(view, "#new-service-entry[aria-controls='service-entry-form']")
      assert has_element?(view, "#service-entry-form.hidden")

      view
      |> form("#service-entry-form",
        service_entry: %{
          template: c.template.name,
          application: "nobody",
          source: c.production.name
        }
      )
      |> render_submit()

      assert has_element?(
               view,
               "#flash-error",
               TemplateServiceEntryController.message(:not_found, "nobody", c.template.name)
             )

      assert has_element?(view, "#service-entry-form input[value='nobody']")
      refute has_element?(view, "#service-entry-form.hidden")
      assert Repo.aggregate(TemplateServiceEntry, :count) == 0
    end

    test "shows no entries to a person who registers the service and may not deploy it", c do
      :ok = entry_set(c)
      registrar = person_fixture()
      bind_role(registrar, "ehos.registrar", {:application, c.service_app.id})

      {:ok, view, _html} =
        live(log_in_person(c.conn, registrar), ~p"/applications/#{c.service}")

      refute has_element?(view, "#object-tab-previews")
      refute has_element?(view, "#service-entries")
    end

    # #2386: its entries copy it into previews of other applications, each with its environment
    # template, so a reader of only them gets no template switcher.
    test "shows its entries with no template switcher to a reader of only them", c do
      :ok = entry_set(c)
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator", {:application, c.service_app.id})

      {:ok, view, _html} = templates_tab(c, operator, c.service)

      assert has_element?(view, "#service-entries-list", c.caller)
      refute has_element?(view, "#template-switcher")
      refute has_element?(view, "#previews-limits")
    end

    test "says when the entry or the right went after the page was shown", c do
      :ok = entry_set(c)
      {:ok, view, _html} = templates_tab(c, c.deployer, c.service)
      button = "#remove-service-entry-#{entry_id()}"

      Repo.delete_all(where(Ehos.Authority.RoleBinding, principal_id: ^c.deployer.id))
      view |> element(button) |> render_click()

      assert has_element?(
               view,
               "#flash-error",
               "You cannot change the service entries of #{c.service}. It needs " <>
                 "ehos.application.deploy over #{c.service}."
             )

      {:ok, view, _html} = templates_tab(c, c.admin.person, c.service)
      Repo.delete_all(TemplateServiceEntry)
      view |> element(button) |> render_click()

      assert has_element?(
               view,
               "#flash-error",
               "The service entry #{c.service} for #{c.caller} on the environment template " <>
                 "#{c.template.name} is no longer there."
             )

      render_click(view, "remove_service_entry", %{"entry" => Ecto.UUID.generate()})
      assert has_element?(view, "#flash-error", "no longer listed here")
    end

    test "lists to a deployer of another service none of the entries of this one", c do
      :ok = entry_set(c)
      other = person_fixture()
      another = service_app_fixture(c)
      bind_role(other, "ehos.application_administrator", {:application, another.id})

      {:ok, view, _html} = templates_tab(c, other, another.name)
      assert has_element?(view, "#service-entries-empty", "No service entries name")
      refute has_element?(view, "#service-entry-#{entry_id()}")
    end

    test "says there is no production environment to copy from, and shows no form", c do
      Repo.update_all(Ehos.Environments.Environment, set: [type: :ephemeral])
      {:ok, view, _html} = templates_tab(c, c.deployer, c.service)

      assert has_element?(view, "#no-entry-sources")
      refute has_element?(view, "#service-entry-form")
    end
  end

  describe "the calling application's page" do
    test "lists its entries for whoever may deploy it, with no control", c do
      :ok = entry_set(c)
      {:ok, view, _html} = templates_tab(c, c.admin.person, c.caller)

      assert has_element?(view, "#service-entry-#{entry_id()}", c.production.name)

      refute has_element?(view, "#service-entry-form")
      refute has_element?(view, "#service-entries button")
    end
  end

  describe "Approvals" do
    test "lets the application's side agree to an entry's hosts, withdraw, and remove it", c do
      :ok = entry_set(c)
      {:ok, view, _html} = approvals(c, c.owner)
      id = entry_id()

      assert has_element?(view, "#entry-side-#{id}", "api.office.example.org:443")
      view |> element("#agree-entry-#{id}") |> render_click()

      assert has_element?(view, "#flash-info", "You agreed for #{c.caller}")
      assert has_element?(view, "#entry-side-#{id}", "agreed")
      refute has_element?(view, "#agree-entry-#{id}")

      view |> element("#withdraw-entry-#{id}") |> render_click()
      assert has_element?(view, "#flash-info", "You withdrew the agreement of #{c.caller}")
      assert has_element?(view, "#agree-entry-#{id}")

      assert has_element?(view, "#remove-entry-#{id}[data-confirm*='withdraws the copy there']")
      view |> element("#remove-entry-#{id}") |> render_click()

      assert has_element?(view, "#flash-info", "You removed the service entry #{c.service}")
      refute has_element?(view, "#entry-sides")
      assert Repo.aggregate(TemplateServiceEntry, :count) == 0
    end

    test "lets the application's side remove an entry whose service names no host", c do
      _no_hosts = service_in_production(c)
      :ok = entry_set(c)
      {:ok, view, _html} = approvals(c, c.owner)
      id = entry_id()

      assert has_element?(view, "#entry-side-#{id}", "not needed")
      refute has_element?(view, "#agree-entry-#{id}")
      view |> element("#remove-entry-#{id}") |> render_click()

      assert has_element?(view, "#flash-info", "You removed the service entry #{c.service}")
      assert Repo.aggregate(TemplateServiceEntry, :count) == 0
    end

    test "says why hosts are refused when they changed since the page showed them", c do
      :ok = entry_set(c)
      {:ok, view, _html} = approvals(c, c.owner)

      # A promotion in production names another host after the page showed the entry.
      _more =
        service_in_production(
          c,
          @hosts ++ [%{"host" => "files.office.example.org", "port" => 443}]
        )

      view |> element("#agree-entry-#{entry_id()}") |> render_click()

      assert has_element?(
               view,
               "#flash-error",
               TemplateServiceEntryController.message(:hosts_changed, c.caller, c.template.name)
             )

      assert %TemplateServiceEntry{application_agreed_at: nil} = Repo.one!(TemplateServiceEntry)
    end

    test "says an entry or an agreement is gone when it went after the page was shown", c do
      :ok = entry_set(c)
      {:ok, _listed} = agree(c)
      {:ok, view, _html} = approvals(c, c.owner)
      id = entry_id()

      {:ok, _withdrawn} =
        TemplateEntries.withdraw_service_entry(
          Scope.for_person(c.owner),
          c.caller,
          c.template.name,
          c.service
        )

      view |> element("#withdraw-entry-#{id}") |> render_click()

      assert has_element?(
               view,
               "#flash-error",
               "The agreement of #{c.caller} to the hosts of #{c.service} on the environment " <>
                 "template #{c.template.name} is no longer given."
             )

      Repo.delete_all(TemplateServiceEntry)
      view |> element("#remove-entry-#{id}") |> render_click()

      assert has_element?(
               view,
               "#flash-error",
               "The service entry #{c.service} for #{c.caller} on the environment template " <>
                 "#{c.template.name} is no longer there."
             )
    end

    test "acts only on a row it showed", c do
      :ok = entry_set(c)
      {:ok, view, _html} = approvals(c, c.owner)

      render_click(view, "remove_entry", %{"entry" => Ecto.UUID.generate()})
      assert has_element?(view, "#flash-error", "no longer listed here")

      render_click(view, "remove_entry", %{})
      assert has_element?(view, "#flash-error", "no longer listed here")
      assert Repo.aggregate(TemplateServiceEntry, :count) == 1
    end

    test "says the right is gone when it went after the page was shown", c do
      :ok = entry_set(c)
      {:ok, view, _html} = approvals(c, c.owner)
      Repo.delete_all(where(Ehos.Authority.RoleBinding, principal_id: ^c.owner.id))
      bind_role(c.owner, "ehos.process_owner", {:application, c.service_app.id})

      view |> element("#remove-entry-#{entry_id()}") |> render_click()

      assert has_element?(view, "#flash-error", "It needs ehos.release.approve over #{c.caller}")
      assert Repo.aggregate(TemplateServiceEntry, :count) == 1
    end

    test "lists nothing to an approver of another application, or in one environment only", c do
      :ok = entry_set(c)

      another = person_fixture()
      bind_role(another, "ehos.process_owner", {:application, c.service_app.id})

      one_environment = person_fixture()

      bind_role(
        one_environment,
        "ehos.process_owner",
        {:application, c.caller_app.id, c.production.id}
      )

      for person <- [another, one_environment] do
        {:ok, view, _html} = approvals(c, person)
        refute has_element?(view, "#entry-sides")
      end
    end
  end

  describe "a copy and the template" do
    test "the preview marks a utility service its template copied, and the API says so", c do
      :ok = entry_set(c)

      {:ok, _listed} =
        TemplateEntries.agree_service_entry(
          Scope.for_person(c.owner),
          c.caller,
          c.template.name,
          c.service,
          ["api.office.example.org:443"]
        )

      preview = preview(c, c.caller)

      {:ok, _deployed} =
        Deployments.deploy(c.admin, preview, @image, caller_manifest(c.caller, [c.service]))

      {:ok, view, _html} =
        live(
          log_in_person(c.conn, c.admin.person),
          ~p"/applications/#{c.caller}/environments/#{preview.name}"
        )

      assert has_element?(view, "#service-from-template-#{c.service}", c.template.name)

      {:ok, %{token: token}} = ehos_credential(c.admin.person)

      conn =
        build_conn()
        |> put_req_header("authorization", "Bearer #{token}")
        |> get(~p"/api/v1/applications/#{c.caller}/environments/#{preview.name}/services")

      assert [%{"service" => service, "from_template" => template}] =
               json_response(conn, 200)["requests"]

      assert {service, template} == {c.service, c.template.name}
    end

    test "the template's page counts each application's service entries", c do
      :ok = entry_set(c)

      {:ok, view, _html} =
        live(
          log_in_person(c.conn, c.admin.person),
          ~p"/installation/templates/#{c.template.name}"
        )

      assert view |> element("#template-service-entries-#{c.caller}") |> render_text() == "1"
    end

    test "the template's page counts for a deployer only the entries of their services", c do
      :ok = entry_set(c)
      another = service_app_fixture(c)
      other = person_fixture()
      bind_role(other, "ehos.application_administrator", {:application, another.id})

      {:ok, view, _html} =
        live(log_in_person(c.conn, c.deployer), ~p"/installation/templates/#{c.template.name}")

      assert view |> element("#template-service-entries-#{c.caller}") |> render_text() == "1"

      {:ok, view, _html} =
        live(log_in_person(c.conn, other), ~p"/installation/templates/#{c.template.name}")

      refute has_element?(view, "#template-service-entries-#{c.caller}")
      assert has_element?(view, "#template-entries-others")
    end
  end
end
