defmodule EhosWeb.EphemeralEnvironmentsTest do
  # Stage 8, step 1 (#468, D-98, D-100): ephemeral environments through EHOS's API and the console,
  # with the same decisions, records and sentences.
  #
  # Not async: it makes the installation's default template, which is unique across the database
  # (see Ehos.Environments.TemplatesTest).
  use EhosWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Environments
  alias Ehos.Environments.{ClusterMock, SettingsImpl, SettingsMock, Templates}
  alias Ehos.Repo

  @moduletag evidence: "D-98"

  setup :verify_on_exit!

  setup do
    mock_environment_status({:error, :not_found})
    mock_environment_statuses({:ok, %{}})
    mock_apply_environment()
    mock_delete_environment()

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")

    {:ok, _} =
      Templates.create(Scope.for_person(administrator), %{
        "name" => "standard",
        "default" => true,
        "seed_profile" => "demo"
      })

    ledger = Repo.insert!(%Application{name: "ledger"})
    deployer = person_fixture()
    bind_role(deployer, "ehos.application_administrator", {:application, ledger.id})

    %{admin: administrator, deployer: deployer, ledger: ledger}
  end

  # The installation's caps, for this test alone.
  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)

    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("content-type", "application/json")
  end

  describe "the API" do
    test "makes, extends and removes an ephemeral environment of the deployer's application", c do
      assert %{
               "environment" => %{
                 "name" => "ledger-pr-1",
                 "type" => "ephemeral",
                 "application" => "ledger",
                 "template" => "standard",
                 "expires_at" => expires_at,
                 # D-98: the profile its template names, copied when it was made.
                 "seed_profile" => "demo",
                 # D-161: it takes its template's role entries and people agreement by default.
                 "template_entries" => true
               }
             } =
               c.conn
               |> as(c.deployer)
               |> post(~p"/api/v1/environments", %{
                 name: "ledger-pr-1",
                 type: "ephemeral",
                 application: "ledger",
                 expires_in: 3600
               })
               |> json_response(201)

      assert %{"environment" => %{"expires_at" => extended}} =
               c.conn
               |> as(c.deployer)
               |> post(~p"/api/v1/environments/ledger-pr-1/extend", %{expires_in: 48 * 3600})
               |> json_response(200)

      assert extended > expires_at

      assert %{
               "error" => "expiry_too_long",
               "message" => "An ephemeral environment lives at most" <> _
             } =
               c.conn
               |> as(c.deployer)
               |> post(~p"/api/v1/environments/ledger-pr-1/extend", %{expires_in: 1_000_000})
               |> json_response(422)

      assert %{"environment" => %{"name" => "ledger-pr-1"}} =
               c.conn
               |> as(c.deployer)
               |> delete(~p"/api/v1/environments/ledger-pr-1", %{confirm: "ledger-pr-1"})
               |> json_response(200)
    end

    @tag evidence: "D-161"
    test "makes an ephemeral environment that takes nothing from its template's role entries",
         c do
      assert %{"environment" => %{"name" => "ledger-pr-2", "template_entries" => false}} =
               c.conn
               |> as(c.deployer)
               |> post(~p"/api/v1/environments", %{
                 name: "ledger-pr-2",
                 type: "ephemeral",
                 application: "ledger",
                 template_entries: false
               })
               |> json_response(201)

      assert %{"error" => "invalid", "fields" => %{"template_entries" => [_]}} =
               c.conn
               |> as(c.deployer)
               |> post(~p"/api/v1/environments", %{
                 name: "ledger-pr-3",
                 type: "ephemeral",
                 application: "ledger",
                 template_entries: "maybe"
               })
               |> json_response(422)
    end

    test "refuses an ephemeral environment without its application, or of another", c do
      assert %{"error" => "application_required"} =
               c.conn
               |> as(c.deployer)
               |> post(~p"/api/v1/environments", %{name: "x-1", type: "ephemeral"})
               |> json_response(422)

      # Asking does not tell which names are applications.
      for name <- ["ledger", "nothing"] do
        assert %{"error" => "forbidden"} =
                 c.conn
                 |> as(person_fixture())
                 |> post(~p"/api/v1/environments", %{
                   name: "x-1",
                   type: "ephemeral",
                   application: name
                 })
                 |> json_response(403)
      end

      Repo.insert!(%Application{name: "other"})

      assert %{"error" => "forbidden"} =
               c.conn
               |> as(c.deployer)
               |> post(~p"/api/v1/environments", %{
                 name: "other-1",
                 type: "ephemeral",
                 application: "other"
               })
               |> json_response(403)
    end
  end

  describe "at the count" do
    @describetag evidence: "D-156"

    test "the API names the environments that hold it, as the console says it", c do
      mock_ephemeral(per_application: 1, per_installation: 6)

      {:ok, held} =
        Ehos.EnvironmentLifecycle.create_ephemeral(Scope.for_person(c.deployer), %{
          "name" => "ledger-pr-1",
          "application" => "ledger"
        })

      body =
        c.conn
        |> as(c.deployer)
        |> post(~p"/api/v1/environments", %{
          name: "ledger-pr-2",
          type: "ephemeral",
          application: "ledger"
        })
        |> json_response(409)

      assert body == %{
               "error" => "too_many_for_application",
               "message" =>
                 "This application has the maximum number of ephemeral environments: 1. " <>
                   "Remove one, then try again.",
               "cap" => 1,
               "environments" => [
                 %{
                   "name" => "ledger-pr-1",
                   "application" => "ledger",
                   "expires_at" => DateTime.to_iso8601(held.expires_at),
                   "build" => nil
                 }
               ],
               "more" => 0
             }
    end

    test "the Environments page lists the environments that hold it, each linked", c do
      mock_ephemeral(per_application: 1, per_installation: 6)

      {:ok, held} =
        Ehos.EnvironmentLifecycle.create_ephemeral(Scope.for_person(c.deployer), %{
          "name" => "ledger-pr-1",
          "application" => "ledger"
        })

      {:ok, view, _html} = live(log_in_person(c.conn, c.deployer), ~p"/environments?new")
      refute has_element?(view, "#at-count")

      view
      |> form("#environment-form",
        environment: %{name: "ledger-pr-2", type: "ephemeral", application: "ledger", hours: "2"}
      )
      |> render_submit()

      assert has_element?(view, "#flash-error", "maximum number of ephemeral environments: 1")
      row = "#at-count-row-#{held.id}"
      assert has_element?(view, "#{row} a[href='/environments/ledger-pr-1']")
      assert has_element?(view, row, "No build")
      assert Environments.get_environment_by_name("ledger-pr-2") == nil

      # What held the count is shown for that request alone, not for the form once it changes.
      view
      |> form("#environment-form", environment: %{name: "ledger-pr-3", type: "ephemeral"})
      |> render_change()

      refute has_element?(view, "#at-count")
    end

    test "the API gives the build running there as the builds API does, without stated commits",
         c do
      mock_ephemeral(per_application: 1, per_installation: 6)
      version = submit_manifest!(c.admin)
      office = Repo.get!(Application, version.application_id)
      bind_role(c.deployer, "ehos.application_administrator", {:application, office.id})

      {:ok, held} =
        Ehos.EnvironmentLifecycle.create_ephemeral(Scope.for_person(c.deployer), %{
          "name" => "office-pr-1",
          "application" => office.name
        })

      digest = "sha256:" <> String.duplicate("a", 64)

      build =
        Repo.insert!(%Ehos.Builds.Build{
          application_id: office.id,
          image: "ghcr.io/empoweredhouse/office@" <> digest,
          image_digest: digest,
          manifest: "{}",
          manifest_digest: version.digest,
          bundle_digest: String.duplicate("e", 64),
          repository: "EmpoweredHouse/office",
          repository_id: 1,
          ref: "refs/pull/1/merge",
          commit: String.duplicate("c", 40),
          event: "pull_request",
          run_id: 41,
          run_attempt: 1,
          stated: %{
            "pull_request" => %{"number" => 1, "title" => "Rooms by floor"},
            "commits" => [%{"commit" => String.duplicate("d", 40), "title" => "Earlier"}]
          },
          registered_by_id: c.deployer.id,
          registered_at: DateTime.utc_now()
        })

      Repo.insert!(%Ehos.Deployments.Deployment{
        application_id: office.id,
        environment_id: held.id,
        manifest_version_id: version.id,
        build_id: build.id,
        image: build.image,
        image_digest: digest,
        manifest_digest: version.digest,
        authority_digest: digest,
        names: [],
        object: "office-office-pr-1",
        state: :active,
        deployed_by_id: c.deployer.id
      })

      assert %{"environments" => [%{"build" => shown}]} =
               c.conn
               |> as(c.deployer)
               |> post(~p"/api/v1/environments", %{
                 name: "office-pr-2",
                 type: "ephemeral",
                 application: office.name
               })
               |> json_response(409)

      # As the builds API gives it, without the commits stated before it.
      assert %{"builds" => [listed]} =
               c.conn
               |> as(c.deployer)
               |> get(~p"/api/v1/applications/#{office.name}/builds")
               |> json_response(200)

      assert shown == Map.update!(listed, "stated", &Map.delete(&1, "commits"))
      assert shown["source"]["run_id"] == 41
      refute Map.has_key?(shown["stated"], "commits")
    end
  end

  describe "the console" do
    test "a deployer makes one for their application, sees when it expires, and extends it", c do
      {:ok, view, _html} = live(log_in_person(c.conn, c.deployer), ~p"/environments?new")

      # A deployer may make only an ephemeral environment, of the applications they deploy.
      assert has_element?(view, "#environment_type option[value=ephemeral]")
      refute has_element?(view, "#environment_type option[value=production]")
      assert has_element?(view, "#environment-application option[value=ledger]")
      assert has_element?(view, "#environment-template option[value=standard]")

      view
      |> form("#environment-form",
        environment: %{
          name: "ledger-pr-2",
          type: "ephemeral",
          application: "ledger",
          template: "standard",
          hours: "2"
        }
      )
      |> render_submit()

      environment = Environments.get_environment_by_name("ledger-pr-2")
      assert environment.application_id == c.ledger.id
      assert has_element?(view, "#environments-#{environment.id}-application", "ledger")
      assert has_element?(view, "#environments-#{environment.id}-expires")

      {:ok, page, _html} = live(log_in_person(c.conn, c.deployer), ~p"/environments/ledger-pr-2")
      assert has_element?(page, "#environment-application", "ledger")
      assert has_element?(page, "#environment-template", "standard")

      page |> form("#extend-environment", extend: %{hours: "100"}) |> render_submit()
      assert has_element?(page, "#flash-info", "now expires at")

      assert DateTime.compare(
               Environments.get_environment_by_name("ledger-pr-2").expires_at,
               environment.expires_at
             ) == :gt

      page |> form("#extend-environment", extend: %{hours: "1000"}) |> render_submit()
      assert has_element?(page, "#extend_hours-errors", "lives at most 168 hours")
      assert has_element?(page, "#extend_hours[value='1000']")
      # In a line under the row, so the button stays level with the field, which is marked.
      assert has_element?(page, "#extend-environment > #extend_hours-errors")
      assert has_element?(page, "#extend_hours.input-error")
    end

    # #688: the form reads the templates each time it opens, not once with the page.
    test "a template made the default while the list was open is the one the form chooses", c do
      {:ok, view, _html} = live(log_in_person(c.conn, c.deployer), ~p"/environments")
      {:ok, newer} = Templates.create(Scope.for_person(c.admin), %{"name" => "newer"})
      {:ok, _} = Templates.update(Scope.for_person(c.admin), newer, %{"default" => true})

      view |> element("#new-environment") |> render_click()

      assert has_element?(view, "#environment-template option[value=newer][selected]")
    end

    test "the default template stays chosen when the type changes, and an empty life is the default",
         c do
      Repo.insert!(%Application{name: "aaa"})
      {:ok, _} = Templates.create(Scope.for_person(c.admin), %{"name" => "aaa-first"})

      bind_role(
        c.deployer,
        "ehos.application_administrator",
        {:application, Repo.get_by!(Application, name: "aaa").id}
      )

      # An administrator is offered production first, so the template's field appears on the change.
      {:ok, view, _html} = live(log_in_person(c.conn, c.admin), ~p"/environments?new")
      refute has_element?(view, "#environment-template")

      view
      |> form("#environment-form", environment: %{name: "ledger-pr-3", type: "ephemeral"})
      |> render_change()

      assert has_element?(view, "#environment-template option[value=standard][selected]")

      before = DateTime.utc_now(:second)

      view
      |> form("#environment-form",
        environment: %{name: "ledger-pr-3", type: "ephemeral", application: "ledger", hours: ""}
      )
      |> render_submit()

      environment = Environments.get_environment_by_name("ledger-pr-3")
      assert environment.template_id == Templates.get_template_by_name("standard").id
      # The life counts from the decision, which a loaded runner may finish in another second than
      # it inserts the row in (86399 on #795's run), so it is measured from before the submit.
      assert DateTime.diff(environment.expires_at, before) in (24 * 3600)..(24 * 3600 + 5)
    end

    # #1210: in the list, Remove sits at the end of the row, or under the name on a narrow
    # screen, and the typed confirmation opens under the list, never in the row.
    test "the list opens the typed removal under it, for an environment the person may remove",
         c do
      {:ok, environment} =
        Ehos.EnvironmentLifecycle.create_ephemeral(Scope.for_person(c.deployer), %{
          "name" => "ledger-pr-5",
          "application" => "ledger"
        })

      production = environment_fixture(%{type: "production", name: "eu-1210"})
      {:ok, view, _html} = live(log_in_person(c.conn, c.deployer), ~p"/environments")
      row = "#environments-#{environment.id}"

      assert has_element?(view, "#{row} > td:last-child #{row}-remove.hidden")
      assert has_element?(view, "#{row} > td:first-child #{row}-remove-narrow")
      refute has_element?(view, "#remove-ledger-pr-5")

      view |> element("#{row}-remove") |> render_click()
      refute has_element?(view, "#environments #remove-ledger-pr-5")
      assert has_element?(view, "#removing #remove-ledger-pr-5")
      view |> element("#removing-cancel") |> render_click()
      refute has_element?(view, "#removing")

      # Nothing opens for an environment the person may not remove.
      render_click(view, "choose_removal", %{"name" => production.name})
      refute has_element?(view, "#removing")

      # A crafted event opens nothing, and does not end the page.
      render_click(view, "choose_removal", %{})
      render_click(view, "choose_removal", %{"name" => %{"x" => 1}})
      refute has_element?(view, "#removing")

      # A wrong name is said under the field; opened again after Cancel, the field says nothing.
      view |> element("#{row}-remove") |> render_click()
      view |> form("#remove-ledger-pr-5", remove: %{confirm: "ledger"}) |> render_submit()
      assert has_element?(view, "#remove-ledger-pr-5-confirm-errors")
      view |> element("#removing-cancel") |> render_click()
      view |> element("#{row}-remove-narrow") |> render_click()
      refute has_element?(view, "#remove-ledger-pr-5-confirm-errors")
      assert has_element?(view, "#removing-ledger-pr-5[phx-mounted] #remove-ledger-pr-5")
      # The field and its button stand level, as a form in a row with its action does.
      assert has_element?(view, "#remove-ledger-pr-5.form-row")
      view |> form("#remove-ledger-pr-5", remove: %{confirm: "ledger-pr-5"}) |> render_submit()
      assert has_element?(view, "#flash-info", "You removed the environment ledger-pr-5.")
      refute has_element?(view, "#removing")
      refute Environments.get_environment_by_name("ledger-pr-5")
    end

    # Its typed removal goes once the environment does, removed elsewhere while it was open.
    test "the list's typed removal closes once the environment is gone", c do
      {:ok, environment} =
        Ehos.EnvironmentLifecycle.create_ephemeral(Scope.for_person(c.deployer), %{
          "name" => "ledger-pr-6",
          "application" => "ledger"
        })

      {:ok, view, _html} = live(log_in_person(c.conn, c.deployer), ~p"/environments")
      view |> element("#environments-#{environment.id}-remove") |> render_click()
      assert has_element?(view, "#removing #remove-ledger-pr-6")

      {:ok, _removed} =
        Ehos.EnvironmentLifecycle.remove(Scope.for_person(c.deployer), environment, "ledger-pr-6")

      view |> form("#remove-ledger-pr-6", remove: %{confirm: "ledger-pr-6"}) |> render_submit()
      assert has_element?(view, "#flash-error")
      refute has_element?(view, "#removing")
    end

    test "a crafted removal or extension is refused, not a crash", c do
      {:ok, _} =
        Ehos.EnvironmentLifecycle.create_ephemeral(Scope.for_person(c.deployer), %{
          "name" => "ledger-pr-4",
          "application" => "ledger"
        })

      # A refusal is said under the field the form has for it. Hours that are not text are none,
      # which extends by the installation's default (D-98). Each event on a page of its own, so
      # what one said is not taken for the next one's.
      for {event, params, said} <- [
            {"remove", %{"remove" => "ledger-pr-4"}, "#remove_confirm-errors"},
            {"remove", %{"remove" => %{"confirm" => %{"x" => 1}}}, "#remove_confirm-errors"},
            {"extend", %{"extend" => "1"}, "#flash-info"},
            {"extend", %{"extend" => %{"hours" => %{"x" => 1}}}, "#flash-info"},
            {"extend", %{"extend" => %{"hours" => "0"}}, "#extend_hours-errors"}
          ] do
        {:ok, page, _html} =
          live(log_in_person(c.conn, c.deployer), ~p"/environments/ledger-pr-4")

        render_submit(page, event, params)
        assert has_element?(page, said)
        refute has_element?(page, "#{said} p + p")
      end

      assert Environments.get_environment_by_name("ledger-pr-4")
    end

    @tag evidence: "D-100"
    test "a production environment shows no removal to a platform operator", c do
      environment_fixture(%{type: "production", name: "eu"})
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")

      {:ok, view, _html} = live(log_in_person(c.conn, operator), ~p"/environments/eu")
      refute has_element?(view, "#remove-environment")
      refute has_element?(view, "#extend-environment")
    end
  end

  # The installation's ephemeral settings, with `over` in place of what it names.
  defp mock_ephemeral(over),
    do:
      Hammox.stub(SettingsMock, :ephemeral, fn ->
        Map.merge(SettingsImpl.ephemeral(), Map.new(over))
      end)

  defp mock_environment_status(status),
    do: stub(ClusterMock, :environment_status, fn _name -> status end)

  defp mock_environment_statuses(statuses),
    do: stub(ClusterMock, :environment_statuses, fn -> statuses end)

  defp mock_apply_environment,
    do: stub(ClusterMock, :apply_environment, fn _environment -> :ok end)

  defp mock_delete_environment, do: stub(ClusterMock, :delete_environment, fn _name -> :ok end)
end
