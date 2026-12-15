defmodule EhosWeb.ChooseWhatRunsLiveTest do
  # D-156: a person deploys a chosen build to a new or existing ephemeral environment, sees at the
  # count what holds it and frees one, from the deploy page and the Environments list.
  #
  # Not async: the installation's default environment template is unique (see
  # Ehos.Environments.TemplatesTest).
  use EhosWeb.ConnCase, async: false

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.GraphDocumentFixtures
  import Ehos.ResourcesFixtures
  import Hammox
  import Ehos.ClusterMocks

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.Application
  alias Ehos.Audit.Event
  alias Ehos.Builds.Build
  alias Ehos.Deployments.{Deployment, Promotion}
  alias Ehos.Environments
  alias Ehos.Environments.{SettingsImpl, SettingsMock, Templates}
  alias Ehos.Landscape
  alias Ehos.Repo

  @moduletag evidence: "D-156"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("b", 64)
  @commit String.duplicate("c", 40)

  setup :verify_on_exit!

  setup %{conn: conn} do
    mock_apply_application_ok()
    mock_apply_deployment_ok()
    mock_environment_status_not_found()
    mock_environment_statuses({:ok, %{}})
    mock_apply_environment_ok()
    mock_delete_environment()

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    {:ok, version, :created} = Applications.submit_manifest(admin, File.read!(@v2))
    application = Repo.get!(Application, version.application_id)

    # What ledger needs in an ephemeral environment, given by the template it is made from.
    {:ok, template} = Templates.create(admin, %{"name" => "standard", "default" => true})

    {:ok, _} =
      Ehos.Resources.bind_template(admin, template, resource_fixture(serves: :non_production))

    deployer = person_fixture()
    bind_role(deployer, "ehos.application_administrator", {:application, application.id})

    %{
      conn: conn,
      admin: admin,
      administrator: administrator,
      application: application,
      version: version,
      deployer: deployer
    }
  end

  test "deploys a build to a new ephemeral environment made on the deploy page, two decisions",
       c do
    build = build!(c, %{"pull_request" => %{"number" => 12, "title" => "Rooms by floor"}})

    {:ok, deploy, _html} =
      live(
        log_in_person(c.conn, c.deployer),
        ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: build.id]}"
      )

    # The pull request's own name is offered, and the page says what a pull request's pipeline
    # may do to it before the person makes it.
    assert has_element?(deploy, "#deploy-form option[value=':new'][selected]")
    assert has_element?(deploy, "#deployment_new_name[value='ledger-pr-12']")
    assert has_element?(deploy, "#deployment_template option[value='standard'][selected]")
    assert has_element?(deploy, "#deploy-pull-request-environment", "can remove ledger-pr-12")

    deploy
    |> form("#deploy-form", %{
      "deployment" => %{
        "environment" => ":new",
        "new_name" => "ledger-try",
        "template" => "standard"
      }
    })
    |> render_submit()

    environment = Environments.get_environment_by_name("ledger-try")
    assert {environment.application_id, environment.template_entries} == {c.application.id, true}
    assert has_element?(deploy, "#flash-info", "You created the ephemeral environment ledger-try")
    assert has_element?(deploy, "#deploy-preview")
    refute has_element?(deploy, "#deploy-pull-request-environment")
    refute Repo.exists?(Deployment)

    deploy |> element("#confirm-deploy") |> render_click()
    assert_redirect(deploy, ~p"/applications/ledger/environments/#{"ledger-try"}")

    assert %Deployment{build_id: build_id} =
             Repo.one!(from d in Deployment, where: d.environment_id == ^environment.id)

    assert build_id == build.id

    assert Repo.all(
             from e in Event,
               where:
                 e.outcome == :allowed and
                   e.action in ["environment.create", "deployment.deploy"],
               order_by: e.occurred_at,
               select: e.action
           ) == ["environment.create", "deployment.deploy"]
  end

  # D-161, rule 8: the box, ticked at first, makes it without the template's role bindings and
  # people agreement when it is cleared.
  test "makes the new environment without the template's entries when the box is cleared", c do
    build = build!(c, %{})

    {:ok, deploy, _html} =
      live(
        log_in_person(c.conn, c.deployer),
        ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: build.id]}"
      )

    assert has_element?(deploy, "#deployment_template_entries[checked]")

    # Hidden by a turn to an environment that exists and shown again, it keeps what it held:
    # ticked as at first, then cleared.
    render_change(deploy, "validate", %{"deployment" => %{"environment" => ""}})
    render_change(deploy, "validate", %{"deployment" => %{"environment" => ":new"}})
    assert has_element?(deploy, "#deployment_template_entries[checked]")

    render_change(deploy, "validate", %{
      "deployment" => %{"environment" => ":new", "template_entries" => "false"}
    })

    render_change(deploy, "validate", %{"deployment" => %{"environment" => ""}})
    render_change(deploy, "validate", %{"deployment" => %{"environment" => ":new"}})
    refute has_element?(deploy, "#deployment_template_entries[checked]")

    deploy
    |> form("#deploy-form", %{
      "deployment" => %{
        "environment" => ":new",
        "new_name" => "ledger-bare",
        "template" => "standard",
        "template_entries" => "false"
      }
    })
    |> render_submit()

    assert Environments.get_environment_by_name("ledger-bare").template_entries == false
  end

  test "at the count, lists what holds it, removes one, and then deploys", c do
    mock_ephemeral(per_application: 1, per_installation: 6)
    {:ok, held} = ephemeral(c.deployer, "ledger-old")
    deployment!(c, held, build!(c, %{"title" => "An older change"}))
    build = build!(c, %{})

    {:ok, deploy, _html} =
      live(
        log_in_person(c.conn, c.deployer),
        ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: build.id]}"
      )

    submit_new(deploy, "ledger-new")

    assert has_element?(deploy, "#deploy-refused", "maximum number of ephemeral environments: 1")
    assert Environments.get_environment_by_name("ledger-new") == nil

    # #1210: the build in one line, linked to its row among the builds, its title in the link's.
    [older] = Repo.all(from b in Build, where: b.id != ^build.id)
    link = "#at-count-build-#{held.id}"

    assert has_element?(deploy, link <> "[title='An older change']", "branch main · ")
    assert has_element?(deploy, link, String.slice(@commit, 0, 12))

    assert has_element?(
             deploy,
             link <>
               "[href='/applications/ledger/promotions?ref=refs%2Fheads%2Fmain#build-#{older.id}']"
           )

    # Remove opens the typed confirmation under the table, and Cancel closes it. It sits at the
    # end of the row at every width.
    refute has_element?(deploy, "#at-count-remove-#{held.id}-narrow")
    assert has_element?(deploy, "#at-count-remove-#{held.id}")
    refute has_element?(deploy, "#remove-ledger-old")
    deploy |> element("#at-count-remove-#{held.id}") |> render_click()
    refute has_element?(deploy, "#at-count-list #remove-ledger-old")
    assert has_element?(deploy, "#at-count-removing #remove-ledger-old")
    deploy |> element("#at-count-removing-cancel") |> render_click()
    refute has_element?(deploy, "#remove-ledger-old")
    deploy |> element("#at-count-remove-#{held.id}") |> render_click()

    # Removed only by its name, typed.
    deploy |> form("#remove-ledger-old", remove: %{confirm: "ledger-ol"}) |> render_submit()

    assert has_element?(
             deploy,
             "#remove-ledger-old-confirm-errors",
             "Type the environment's name to remove it."
           )

    refute has_element?(deploy, "#flash-error")
    assert Environments.get_environment_by_name("ledger-old")

    # A new preview that lists it again closes the confirmation; opened again, its field shows
    # without the old refusal.
    submit_new(deploy, "ledger-new")
    refute has_element?(deploy, "#remove-ledger-old")
    deploy |> element("#at-count-remove-#{held.id}") |> render_click()
    assert has_element?(deploy, "#remove-ledger-old")
    refute has_element?(deploy, "#remove-ledger-old-confirm-errors")

    deploy |> form("#remove-ledger-old", remove: %{confirm: "ledger-old"}) |> render_submit()
    assert has_element?(deploy, "#flash-info", "You removed the environment ledger-old.")
    # A place is free, so nothing is said to hold the count any more.
    refute has_element?(deploy, "#at-count")
    assert Environments.get_environment_by_name("ledger-old") == nil

    submit_new(deploy, "ledger-new")
    deploy |> element("#confirm-deploy") |> render_click()
    assert_redirect(deploy, ~p"/applications/ledger/environments/#{"ledger-new"}")
  end

  test "at the count, asks again who may remove which once a removal is refused", c do
    mock_ephemeral(per_application: 1, per_installation: 6)
    {:ok, held} = ephemeral(c.deployer, "ledger-old")
    build = build!(c, %{})
    # The deployer's right, given on top of the setup's, is the one lost while the page is open.
    deployer = person_fixture()

    binding =
      bind_role(deployer, "ehos.application_administrator", {:application, c.application.id})

    {:ok, deploy, _html} =
      live(
        log_in_person(c.conn, deployer),
        ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: build.id]}"
      )

    submit_new(deploy, "ledger-new")
    deploy |> element("#at-count-remove-#{held.id}") |> render_click()
    assert has_element?(deploy, "#at-count-removing #remove-ledger-old")

    Repo.delete!(binding)

    render_hook(deploy, "remove_environment", %{
      "name" => "ledger-old",
      "remove" => %{"confirm" => "ledger-old"}
    })

    assert has_element?(deploy, "#flash-error")
    assert Environments.get_environment_by_name("ledger-old")
    refute has_element?(deploy, "#at-count-remove-#{held.id}")
    # Its confirmation closes with it.
    refute has_element?(deploy, "#remove-ledger-old")
  end

  test "at the count, frees the place of an environment another person removed",
       c do
    mock_ephemeral(per_application: 1, per_installation: 6)
    {:ok, held} = ephemeral(c.deployer, "ledger-old")
    build = build!(c, %{})

    {:ok, deploy, _html} =
      live(
        log_in_person(c.conn, c.deployer),
        ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: build.id]}"
      )

    submit_new(deploy, "ledger-new")
    assert has_element?(deploy, "#at-count-row-#{held.id}")
    assert has_element?(deploy, "option[value='ledger-old']")

    # Someone else removes it while the page shows the count.
    {:ok, _} = Ehos.EnvironmentLifecycle.remove(c.admin, held, "ledger-old")

    deploy |> element("#at-count-remove-#{held.id}") |> render_click()
    deploy |> form("#remove-ledger-old", remove: %{confirm: "ledger-old"}) |> render_submit()

    # A place is free, as when the person removes one: the count and its refusal go.
    assert has_element?(
             deploy,
             "#flash-info",
             "ledger-old no longer exists, so a place is free. Preview the deployment again."
           )

    refute has_element?(deploy, "#flash-error")

    refute has_element?(deploy, "#at-count")
    refute has_element?(deploy, "#deploy-refused")
    refute has_element?(deploy, "option[value='ledger-old']")
  end

  test "at the count, a removal also drops another environment removed meanwhile", c do
    mock_ephemeral(per_application: 2, per_installation: 6)
    {:ok, one} = ephemeral(c.deployer, "ledger-one")
    {:ok, two} = ephemeral(c.deployer, "ledger-two")
    build = build!(c, %{})

    {:ok, deploy, _html} =
      live(
        log_in_person(c.conn, c.deployer),
        ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: build.id]}"
      )

    submit_new(deploy, "ledger-new")
    {:ok, _} = Ehos.EnvironmentLifecycle.remove(c.admin, one, "ledger-one")

    deploy |> element("#at-count-remove-#{two.id}") |> render_click()
    deploy |> form("#remove-ledger-two", remove: %{confirm: "ledger-two"}) |> render_submit()

    assert has_element?(deploy, "#flash-info", "You removed the environment ledger-two.")
    refute has_element?(deploy, "option[value='ledger-one']")
    refute has_element?(deploy, "option[value='ledger-two']")
  end

  test "at the count, says why a removal was refused beside a place freed by another one", c do
    mock_ephemeral(per_application: 2, per_installation: 6)
    {:ok, one} = ephemeral(c.deployer, "ledger-one")
    {:ok, two} = ephemeral(c.deployer, "ledger-two")
    build = build!(c, %{})

    {:ok, deploy, _html} =
      live(
        log_in_person(c.conn, c.deployer),
        ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: build.id]}"
      )

    submit_new(deploy, "ledger-new")
    {:ok, _} = Ehos.EnvironmentLifecycle.remove(c.admin, one, "ledger-one")

    # Refused by the cluster, which still holds ledger-two.
    mock_delete_environment_refused_once("ledger-two")

    deploy |> element("#at-count-remove-#{two.id}") |> render_click()
    deploy |> form("#remove-ledger-two", remove: %{confirm: "ledger-two"}) |> render_submit()

    assert has_element?(deploy, "#flash-info", "ledger-one no longer exists, so a place is free.")
    assert has_element?(deploy, "#flash-error", "EHOS changed nothing. The cluster refused")
    assert Environments.get_environment_by_name("ledger-two")
  end

  test "at the count, keeps what still holds it when the removal is refused for another reason",
       c do
    mock_ephemeral(per_application: 2, per_installation: 6)
    {:ok, one} = ephemeral(c.deployer, "ledger-one")
    {:ok, two} = ephemeral(c.deployer, "ledger-two")
    build = build!(c, %{})

    {:ok, deploy, _html} =
      live(
        log_in_person(c.conn, c.deployer),
        ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: build.id]}"
      )

    submit_new(deploy, "ledger-new")

    # A crafted removal of one the page does not list is refused; both still hold the count.
    render_hook(deploy, "remove_environment", %{"name" => "production", "remove" => %{}})

    assert has_element?(deploy, "#at-count-row-#{one.id}")
    assert has_element?(deploy, "#at-count-row-#{two.id}")
    assert has_element?(deploy, "#deploy-refused")
  end

  # #1255: a removal names the environment the page showed; one it showed none for is refused.
  test "a removal sent for an environment the page offers no Remove for is in the flash", c do
    {:ok, _} = ephemeral(c.deployer, "ledger-old")
    build = build!(c, %{})

    {:ok, deploy, _html} =
      live(
        log_in_person(c.conn, c.deployer),
        ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: build.id]}"
      )

    render_hook(deploy, "remove_environment", %{
      "name" => "ledger-old",
      "remove" => %{"confirm" => "ledger"}
    })

    assert has_element?(deploy, "#flash-error", "That environment no longer exists.")
    assert Environments.get_environment_by_name("ledger-old")
  end

  test "at the installation's count, offers no Remove for another application's environment", c do
    mock_ephemeral(per_application: 6, per_installation: 2)
    {:ok, _} = ephemeral(c.deployer, "ledger-old")
    other = Repo.insert!(%Application{name: "other"})

    {:ok, theirs} =
      Ehos.EnvironmentLifecycle.create_ephemeral(c.admin, %{
        "name" => "other-1",
        "application" => other.name
      })

    build = build!(c, %{})

    {:ok, deploy, _html} =
      live(
        log_in_person(c.conn, c.deployer),
        ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: build.id]}"
      )

    submit_new(deploy, "ledger-new")

    assert has_element?(
             deploy,
             "#deploy-refused",
             "ehos.platform_operator can remove any of them"
           )

    assert has_element?(deploy, "#at-count-row-#{theirs.id}")
    refute has_element?(deploy, "#at-count-remove-#{theirs.id}")
    assert has_element?(deploy, "#at-count-remove-#{held_id("ledger-old")}")

    # Nor its typed confirmation, asked for by its name.
    render_click(deploy, "choose_removal", %{"name" => "other-1"})
    refute has_element?(deploy, "#remove-other-1")

    # A crafted removal of it is refused by the decision all the same.
    render_hook(deploy, "remove_environment", %{
      "name" => "other-1",
      "remove" => %{"confirm" => "other-1"}
    })

    assert has_element?(deploy, "#flash-error", "You cannot make this change to the environment.")
    assert Environments.get_environment_by_name("other-1")
  end

  test "says before a deployment that it withdraws a promotion waiting for the candidate there",
       c do
    {:ok, environment} = ephemeral(c.deployer, "ledger-pr-3")
    candidate = deployment!(c, environment, build!(c, %{}))
    production = environment_fixture(%{type: "production"})
    promotion!(c, candidate, production)
    build = build!(c, %{})

    {:ok, deploy, _html} =
      live(
        log_in_person(c.conn, c.deployer),
        ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: build.id]}"
      )

    deploy
    |> form("#deploy-form", %{"deployment" => %{"environment" => "ledger-pr-3"}})
    |> render_submit()

    assert has_element?(deploy, "#deploy-withdraws-promotion", "EHOS withdraws that promotion")
    # The name is a pull request's: its pipeline may deploy over it, or remove it.
    assert has_element?(deploy, "#deploy-preview-pull-request", "can remove ledger-pr-3")
  end

  test "keeps the offered name and template when a person turns to a new environment", c do
    {:ok, _} = ephemeral(c.deployer, "ledger-old")
    build = build!(c, %{"pull_request" => %{"number" => 7, "title" => "Lend for longer"}})

    {:ok, deploy, _html} =
      live(
        log_in_person(c.conn, c.deployer),
        ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: build.id]}"
      )

    refute has_element?(deploy, "#deployment_new_name")

    deploy
    |> form("#deploy-form", %{"deployment" => %{"environment" => ":new"}})
    |> render_change()

    assert has_element?(deploy, "#deployment_new_name[value='ledger-pr-7']")
    assert has_element?(deploy, "#deployment_template option[value='standard'][selected]")
  end

  test "drops what held the count once a person chooses an environment that exists", c do
    mock_ephemeral(per_application: 1, per_installation: 6)
    {:ok, _} = ephemeral(c.deployer, "ledger-old")
    build = build!(c, %{})

    {:ok, deploy, _html} =
      live(
        log_in_person(c.conn, c.deployer),
        ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: build.id]}"
      )

    submit_new(deploy, "ledger-new")
    assert has_element?(deploy, "#at-count")

    deploy
    |> form("#deploy-form", %{"deployment" => %{"environment" => "ledger-old"}})
    |> render_change()

    refute has_element?(deploy, "#at-count")
    refute has_element?(deploy, "#deploy-refused")
  end

  test "a new environment's name refused is said under the name", c do
    {:ok, _} = ephemeral(c.deployer, "ledger-old")
    build = build!(c, %{})

    {:ok, deploy, _html} =
      live(
        log_in_person(c.conn, c.deployer),
        ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: build.id]}"
      )

    submit_new(deploy, "ledger-old")

    assert has_element?(deploy, "#deployment_new_name-errors", "The name is already")
    refute has_element?(deploy, "#deploy-refused")
  end

  test "keeps a refused image under its field through a change of the form", c do
    {:ok, _} = ephemeral(c.deployer, "ledger-old")
    {:ok, deploy, _html} = live(log_in_person(c.conn, c.deployer), ~p"/deploy")

    render_submit(deploy, "preview", %{
      "deployment" => %{
        "environment" => "ledger-old",
        "image" => "not-pinned",
        "manifest" => "{}"
      }
    })

    assert has_element?(deploy, "#deployment_image-errors", "The image has no valid digest.")

    render_change(deploy, "validate", %{
      "deployment" => %{"environment" => "ledger-old", "image" => "still", "manifest" => "{}"}
    })

    assert has_element?(deploy, "#deployment_image-errors", "The image has no valid digest.")
  end

  test "a crafted choice of a new environment without a build is refused, not a crash", c do
    {:ok, _} = ephemeral(c.deployer, "ledger-old")
    {:ok, deploy, _html} = live(log_in_person(c.conn, c.deployer), ~p"/deploy")

    render_change(deploy, "validate", %{"deployment" => %{"environment" => ":new"}})
    refute has_element?(deploy, "#deployment_new_name")

    render_submit(deploy, "preview", %{
      "deployment" => %{"environment" => ":new", "image" => @image, "manifest" => "{}"}
    })

    assert has_element?(
             deploy,
             "#deployment_environment-errors",
             "Choose an environment that you can deploy to."
           )

    assert Environments.get_environment_by_name("ledger-new") == nil
  end

  test "the Builds tab offers no deployment where no environment template exists", c do
    build = build!(c, %{})
    {:ok, _} = Ehos.Secrets.remove_template(c.admin, Templates.get_template_by_name("standard"))

    {:ok, view, _html} =
      live(log_in_person(c.conn, c.deployer), ~p"/applications/ledger/promotions")

    assert has_element?(view, "#build-#{build.id}")
    refute has_element?(view, "#deploy-build-#{build.id}")
  end

  test "at the installation's count, leads to the own page of an environment of no application",
       c do
    mock_ephemeral(per_application: 6, per_installation: 2)
    {:ok, _} = ephemeral(c.deployer, "ledger-old")

    {:ok, uat} =
      Ehos.EnvironmentLifecycle.create(Scope.release(), %{name: "uat", type: "ephemeral"})

    build = build!(c, %{})

    {:ok, deploy, _html} =
      live(
        log_in_person(c.conn, c.administrator),
        ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: build.id]}"
      )

    submit_new(deploy, "ledger-new")

    # Removing it takes every application's deployments there, which its own page says (D-133).
    assert has_element?(
             deploy,
             ~s(#at-count-remove-#{uat.id}[href="/installation/environments/uat#environment-removal"])
           )

    assert has_element?(deploy, "button#at-count-remove-#{held_id("ledger-old")}")

    render_click(deploy, "choose_removal", %{"name" => "uat"})
    refute has_element?(deploy, "#remove-uat")

    render_hook(deploy, "remove_environment", %{
      "name" => "uat",
      "remove" => %{"confirm" => "uat"}
    })

    assert has_element?(deploy, "#flash-error", "Remove uat on its own page")
    assert Environments.get_environment_by_name("uat")

    # The deployer, who may not remove it, gets none.
    {:ok, deploy, _html} =
      live(
        log_in_person(c.conn, c.deployer),
        ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: build.id]}"
      )

    submit_new(deploy, "ledger-new")
    assert has_element?(deploy, "#at-count-row-#{uat.id}")
    refute has_element?(deploy, "#at-count-remove-#{uat.id}")
  end

  # #1255: a name is free again once its environment is removed; a list removes the one it showed.
  test "the Environments list removes no environment made since under a name it showed", c do
    {:ok, shown} = ephemeral(c.deployer, "ledger-old")
    {:ok, view, _html} = live(log_in_person(c.conn, c.deployer), ~p"/installation/environments")
    view |> element("#environments-#{shown.id}-remove") |> render_click()

    {:ok, _} = Ehos.EnvironmentLifecycle.remove(c.admin, shown, "ledger-old")
    {:ok, again} = ephemeral(c.deployer, "ledger-old")

    view |> form("#remove-ledger-old", remove: %{confirm: "ledger-old"}) |> render_submit()

    assert has_element?(view, "#flash-error", "That environment no longer exists.")
    assert Environments.get_environment_by_name("ledger-old").id == again.id
    # The list read again shows the new one, and the confirmation of the one gone closes.
    assert has_element?(view, "#environments-#{again.id}-remove")
    refute has_element?(view, "#remove-ledger-old")

    # Nor does a Remove of the row shown before open a confirmation for the new one.
    render_click(view, "choose_removal", %{"name" => "ledger-old", "id" => shown.id})
    refute has_element?(view, "#remove-ledger-old")
  end

  test "the Environments list removes nothing by name once a reload closed the confirmation", c do
    {:ok, shown} = ephemeral(c.deployer, "ledger-old")
    {:ok, view, _html} = live(log_in_person(c.conn, c.deployer), ~p"/installation/environments")
    view |> element("#environments-#{shown.id}-remove") |> render_click()

    {:ok, _} = Ehos.EnvironmentLifecycle.remove(c.admin, shown, "ledger-old")
    {:ok, again} = ephemeral(c.deployer, "ledger-old")

    # The list reads itself again, and closes the confirmation of the one gone, while the
    # person's removal is on its way.
    send(view.pid, :refresh)
    render_async(view)
    refute has_element?(view, "#remove-ledger-old")

    render_submit(view, "remove_environment", %{
      "name" => "ledger-old",
      "remove" => %{"confirm" => "ledger-old"}
    })

    assert has_element?(view, "#flash-error", "That environment no longer exists.")
    assert Environments.get_environment_by_name("ledger-old").id == again.id
  end

  test "the deploy page removes no environment made since under a name the count showed", c do
    mock_ephemeral(per_application: 1, per_installation: 6)
    {:ok, shown} = ephemeral(c.deployer, "ledger-old")
    build = build!(c, %{})

    {:ok, deploy, _html} =
      live(
        log_in_person(c.conn, c.deployer),
        ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: build.id]}"
      )

    submit_new(deploy, "ledger-new")
    deploy |> element("#at-count-remove-#{shown.id}") |> render_click()

    {:ok, _} = Ehos.EnvironmentLifecycle.remove(c.admin, shown, "ledger-old")
    {:ok, again} = ephemeral(c.deployer, "ledger-old")

    deploy |> form("#remove-ledger-old", remove: %{confirm: "ledger-old"}) |> render_submit()

    assert has_element?(
             deploy,
             "#flash-info",
             "ledger-old no longer exists, so a place is free. Preview the deployment again."
           )

    assert Environments.get_environment_by_name("ledger-old").id == again.id
  end

  test "removes an ephemeral environment from the Environments list, by its name", c do
    {:ok, environment} = ephemeral(c.deployer, "ledger-old")
    production = environment_fixture(%{type: "production"})

    # D-133: one of no application is removed on its own page, which says whose deployments go;
    # the list leads there.
    {:ok, uat} =
      Ehos.EnvironmentLifecycle.create(Scope.release(), %{name: "uat", type: "ephemeral"})

    {:ok, view, _html} =
      live(log_in_person(c.conn, c.administrator), ~p"/installation/environments")

    assert has_element?(
             view,
             ~s(#environments-#{uat.id}-remove[href="/installation/environments/uat#environment-removal"])
           )

    render_click(view, "choose_removal", %{"name" => "uat"})
    refute has_element?(view, "#remove-uat")

    # Nor is it removed from the list by a crafted event: its own page says whose deployments go.
    render_hook(view, "remove_environment", %{"name" => "uat", "remove" => %{"confirm" => "uat"}})
    assert has_element?(view, "#flash-error", "Remove uat on its own page")
    assert Environments.get_environment_by_name("uat")
    view |> element("#environments-#{environment.id}-remove") |> render_click()
    assert has_element?(view, "#removing #remove-ledger-old-help", "cannot undo")

    {:ok, view, _html} = live(log_in_person(c.conn, c.deployer), ~p"/installation/environments")

    assert has_element?(view, "#environments-#{environment.id}-remove")
    # A production environment, which the deployer may not remove, has none.
    refute has_element?(view, "#environments-#{production.id}-remove")

    view |> element("#environments-#{environment.id}-remove") |> render_click()
    view |> form("#remove-ledger-old", remove: %{confirm: "ledger"}) |> render_submit()

    # The wrong name is said under the field, and the confirmation stays open.
    assert has_element?(
             view,
             "#removing #remove-ledger-old-confirm-errors",
             "Type the environment's name to remove it."
           )

    assert Environments.get_environment_by_name("ledger-old")

    view |> form("#remove-ledger-old", remove: %{confirm: "ledger-old"}) |> render_submit()

    assert has_element?(view, "#flash-info", "You removed the environment ledger-old.")
    refute has_element?(view, "#environments-#{environment.id}")
    assert Environments.get_environment_by_name("ledger-old") == nil
  end

  test "the Builds tab shows in which ephemeral environments each build runs", c do
    {:ok, one} = ephemeral(c.deployer, "ledger-a")
    {:ok, two} = ephemeral(c.deployer, "ledger-b")
    running = build!(c, %{})
    idle = build!(c, %{})
    deployment!(c, one, running)
    deployment!(c, two, running)

    {:ok, view, _html} =
      live(log_in_person(c.conn, c.deployer), ~p"/applications/ledger/promotions")

    assert has_element?(view, "#build-running-#{running.id} a", "ledger-a")
    assert has_element?(view, "#build-running-#{running.id} a", "ledger-b")
    refute has_element?(view, "#build-running-#{idle.id} a")
  end

  # Chooses a new environment, which shows its fields, then previews.
  defp submit_new(view, name) do
    view
    |> form("#deploy-form", %{"deployment" => %{"environment" => ":new"}})
    |> render_change()

    view
    |> form("#deploy-form", %{
      "deployment" => %{"environment" => ":new", "new_name" => name, "template" => "standard"}
    })
    |> render_submit()
  end

  defp ephemeral(person, name),
    do:
      Ehos.EnvironmentLifecycle.create_ephemeral(Scope.for_person(person), %{
        "name" => name,
        "application" => "ledger"
      })

  defp held_id(name), do: Environments.get_environment_by_name(name).id

  defp build!(c, stated) do
    build =
      Repo.insert!(%Build{
        application_id: c.application.id,
        image: @image,
        image_digest: "sha256:" <> String.duplicate("b", 64),
        manifest: File.read!(@v2),
        manifest_digest: "sha256:" <> String.duplicate("d", 64),
        bundle_digest: String.duplicate("e", 64),
        repository_id: 7,
        repository: "EmpoweredHouse/ledger",
        ref: "refs/heads/main",
        commit: @commit,
        event: "push",
        run_id: System.unique_integer([:positive]),
        run_attempt: 1,
        stated: stated,
        registered_by_id: c.administrator.id,
        registered_at: DateTime.utc_now()
      })

    {:ok, set} = Landscape.read("ledger", [ledger_graph()])
    :ok = Landscape.keep_for_build(build.id, build.application_id, set)
    build
  end

  defp deployment!(c, environment, build) do
    Repo.insert!(%Deployment{
      application_id: c.application.id,
      environment_id: environment.id,
      manifest_version_id: c.version.id,
      build_id: build.id,
      image: @image,
      image_digest: "sha256:" <> String.duplicate("b", 64),
      manifest_digest: c.version.digest,
      authority_digest: c.version.authority_digest,
      names: [],
      object: "ledger-#{environment.name}",
      state: :active,
      deployed_by_id: c.administrator.id
    })
  end

  defp promotion!(c, candidate, production) do
    Repo.insert!(%Promotion{
      application_id: candidate.application_id,
      candidate_id: candidate.id,
      environment_id: production.id,
      manifest_version_id: candidate.manifest_version_id,
      image: candidate.image,
      image_digest: candidate.image_digest,
      manifest_digest: candidate.manifest_digest,
      authority_digest: candidate.authority_digest,
      state: :requested,
      requested_by_id: c.administrator.id
    })
  end

  # The installation's ephemeral settings, with `over` in place of what it names.
  defp mock_ephemeral(over),
    do:
      Hammox.stub(SettingsMock, :ephemeral, fn ->
        Map.merge(SettingsImpl.ephemeral(), Map.new(over))
      end)

  defp mock_environment_statuses(statuses),
    do: stub(Environments.ClusterMock, :environment_statuses, fn -> statuses end)

  defp mock_delete_environment,
    do: stub(Environments.ClusterMock, :delete_environment, fn _name -> :ok end)

  defp mock_delete_environment_refused_once(name),
    do: expect(Environments.ClusterMock, :delete_environment, fn ^name -> {:error, :refused} end)
end
