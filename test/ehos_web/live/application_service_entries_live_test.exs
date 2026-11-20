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
        ~p"/applications/#{application}?#{[tab: "template-defaults"]}"
      )

  defp render_text(element),
    do: element |> render() |> LazyHTML.from_fragment() |> LazyHTML.text() |> String.trim()

  defp row(c), do: "#service-entry-#{c.template.name}-#{c.caller}"

  describe "the utility service's page" do
    test "lets whoever may deploy it add and remove an entry", c do
      {:ok, view, _html} = templates_tab(c, c.deployer, c.service)
      assert has_element?(view, "#service-entries-list", "No service entries name")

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
      assert has_element?(view, row(c), "api.office.example.org:443")
      assert has_element?(view, row(c), "waits")

      button = "#remove-service-entry-#{c.template.name}-#{c.caller}"
      assert has_element?(view, "#{button}[data-confirm*='withdraws the copy there']")
      view |> element(button) |> render_click()

      assert has_element?(view, "#flash-info", "You removed the service entry #{c.service}")
      refute has_element?(view, row(c))
      assert Repo.aggregate(TemplateServiceEntry, :count) == 0
    end

    test "says why an entry is refused, and keeps what the form held", c do
      {:ok, view, _html} = templates_tab(c, c.deployer, c.service)

      view
      |> form("#service-entry-form",
        service_entry: %{
          template: c.template.name,
          application: "nobody",
          source: c.production.name
        }
      )
      |> render_submit()

      assert has_element?(view, "#flash-error")
      assert has_element?(view, "#service-entry-form input[value='nobody']")
      assert Repo.aggregate(TemplateServiceEntry, :count) == 0
    end

    test "shows no entries to a person who registers the service and may not deploy it", c do
      :ok = entry_set(c)
      registrar = person_fixture()
      bind_role(registrar, "ehos.registrar", {:application, c.service_app.id})

      {:ok, view, _html} =
        live(log_in_person(c.conn, registrar), ~p"/applications/#{c.service}")

      refute has_element?(view, "#tab-template-defaults")
      refute has_element?(view, "#service-entries")
    end
  end

  describe "the calling application's page" do
    test "lists its entries for whoever may deploy it, with no control", c do
      :ok = entry_set(c)
      {:ok, view, _html} = templates_tab(c, c.admin.person, c.caller)

      assert has_element?(
               view,
               "#service-entry-#{c.template.name}-#{c.service}",
               c.production.name
             )

      refute has_element?(view, "#service-entry-form")
      refute has_element?(view, "#service-entries button")
    end
  end

  describe "Approvals" do
    test "lets the application's side agree to an entry's hosts, withdraw, and remove it", c do
      :ok = entry_set(c)
      {:ok, view, _html} = live(log_in_person(c.conn, c.owner), ~p"/promotions")
      id = "#{c.template.name}-#{c.caller}-#{c.service}"

      assert has_element?(view, "#entry-side-#{id}", "api.office.example.org:443")
      view |> element("#agree-entry-#{id}") |> render_click()

      assert has_element?(view, "#flash-info", "You agreed for #{c.caller}")
      assert has_element?(view, "#entry-side-#{id}", "agreed")

      view |> element("#withdraw-entry-#{id}") |> render_click()
      assert has_element?(view, "#flash-info", "You withdrew the agreement of #{c.caller}")
      assert has_element?(view, "#agree-entry-#{id}")

      assert has_element?(view, "#remove-entry-#{id}[data-confirm*='withdraws the copy there']")
      view |> element("#remove-entry-#{id}") |> render_click()

      assert has_element?(view, "#flash-info", "You removed the service entry #{c.service}")
      refute has_element?(view, "#entry-sides")
      assert Repo.aggregate(TemplateServiceEntry, :count) == 0
    end

    test "says why hosts are refused when they changed since the page showed them", c do
      :ok = entry_set(c)
      {:ok, view, _html} = live(log_in_person(c.conn, c.owner), ~p"/promotions")

      render_click(view, "agree_entry", %{
        "template" => c.template.name,
        "application" => c.caller,
        "service" => c.service,
        "hosts" => "old.example.org:443"
      })

      assert has_element?(view, "#flash-error")
      assert %TemplateServiceEntry{application_agreed_at: nil} = Repo.one!(TemplateServiceEntry)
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
          ~p"/applications/#{c.caller}?#{[environment: preview.name]}"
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
        live(log_in_person(c.conn, c.admin.person), ~p"/templates/#{c.template.name}")

      assert view |> element("#template-service-entries-#{c.caller}") |> render_text() == "1"
    end
  end
end
