defmodule EhosWeb.PromotionsBuildsLiveTest do
  # D-146 (#1045), D-235: the tab Promotions lists the builds its CI registered, newest first and by
  # ref, with links built from GitHub's token's fields alone, and deploys one to an ephemeral
  # environment of the application where the person may deploy.
  use EhosWeb.ConnCase, async: true, group: :ledger_application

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
  alias Ehos.AssistantFixtures
  alias Ehos.Assistants
  alias Ehos.Builds.Build
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.Deployments.Promotion
  alias Ehos.Environments.{Environment, Templates}
  alias Ehos.Landscape
  alias Ehos.Repo

  # An environment's page reads its state from the cluster when it opens.
  setup do: mock_environment_status_not_found()

  @moduletag evidence: "D-146"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("b", 64)
  @commit String.duplicate("c", 40)

  setup :verify_on_exit!

  setup %{conn: conn} do
    mock_apply_application_ok()
    mock_apply_deployment_ok()

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")

    {:ok, version, :created} =
      Applications.submit_manifest(Scope.for_person(administrator), File.read!(@v2))

    application = Repo.get!(Ehos.Applications.Application, version.application_id)

    %{
      conn: log_in_person(conn, administrator),
      administrator: administrator,
      application: application,
      try: ephemeral!(administrator, application, "try-#{System.unique_integer([:positive])}")
    }
  end

  # One of the application's own ephemeral environments, with what ledger needs bound there.
  defp ephemeral!(administrator, application, name) do
    {:ok, template} =
      Templates.create(Scope.for_person(administrator), %{
        "name" => "sandbox-#{System.unique_integer([:positive])}"
      })

    environment = environment_fixture(%{name: name})

    Repo.update_all(from(e in Environment, where: e.id == ^environment.id),
      set: [
        application_id: application.id,
        template_id: template.id,
        expires_at: DateTime.add(DateTime.utc_now(:second), 1, :day)
      ]
    )

    default_binding_fixture(environment, resource_fixture(serves: :non_production))
    Repo.get!(Environment, environment.id)
  end

  defp build!(c, token, stated \\ %{}, fields \\ []) do
    build =
      Repo.insert!(
        struct(
          Build,
          %{
            application_id: c.application.id,
            image: @image,
            image_digest: "sha256:" <> String.duplicate("b", 64),
            manifest: File.read!(@v2),
            manifest_digest: "sha256:" <> String.duplicate("d", 64),
            bundle_digest: String.duplicate("e", 64),
            stated: stated,
            registered_by_id: c.administrator.id,
            registered_at: DateTime.utc_now()
          }
          |> Map.merge(token)
          |> Map.merge(Map.new(fields))
        )
      )

    {:ok, set} = Landscape.read("ledger", [ledger_graph()])
    :ok = Landscape.keep_for_build(build.id, build.application_id, set)
    build
  end

  defp run(run_id, ref \\ "refs/heads/main"),
    do: %{
      repository_id: 7,
      repository: "EmpoweredHouse/ledger",
      ref: ref,
      commit: @commit,
      event: "push",
      run_id: run_id,
      run_attempt: 1
    }

  test "lists the builds, newest first, the token's fields linked and what was stated as text",
       c do
    older = build!(c, run(40), %{"title" => "Lend a book", "author" => "Ada"})

    newer =
      build!(c, run(41), %{
        "title" => "Pay invoices in złoty",
        "author" => "Zoë Müller",
        "committed_at" => "2026-10-27T09:12:00Z"
      })

    {:ok, view, _html} = live(c.conn, ~p"/applications/ledger/promotions")

    assert has_element?(view, "#object-tab-promotions")
    # The list reads the newest builds only, and says how many at most (#2376).
    assert has_element?(view, "#builds-explained", "shows the 50 newest builds")
    page = view |> render() |> LazyHTML.from_document()
    ids = page |> LazyHTML.query("#builds-list > tbody[id^='build-']") |> LazyHTML.attribute("id")
    assert ids == ["build-#{newer.id}", "build-#{older.id}"]

    source = "#build-source-#{newer.id}"

    assert has_element?(
             view,
             "#{source} a[href='https://github.com/EmpoweredHouse/ledger/commit/#{@commit}']"
           )

    assert has_element?(
             view,
             "#{source} a[href='https://github.com/EmpoweredHouse/ledger/actions/runs/41/attempts/1']"
           )

    assert has_element?(view, "#{source}-stated", "Stated by the run")
    assert has_element?(view, "#{source}-stated", "Pay invoices in złoty")
    assert has_element?(view, "#{source}-stated", "Zoë Müller, 2026-10-27 09:12 UTC")
    # A stated field is never a link.
    refute has_element?(view, "#{source}-stated a")
  end

  test "shows a person's build as stated by them, with no token's link", c do
    build =
      build!(c, %{}, %{"title" => "Try a fix", "commit" => @commit, "ref" => "refs/pull/3/merge"})

    {:ok, view, _html} = live(c.conn, ~p"/applications/ledger/promotions")

    assert has_element?(
             view,
             "#build-source-#{build.id}-stated",
             "Stated by #{c.administrator.email}"
           )

    refute has_element?(view, "#build-source-#{build.id}-token")
    refute has_element?(view, "#build-source-#{build.id}-stated a")
  end

  test "filters the builds by a ref GitHub's token named", c do
    main = build!(c, run(41))
    pull = build!(c, run(42, "refs/pull/7/merge"))

    {:ok, view, _html} = live(c.conn, ~p"/applications/ledger/promotions")

    view |> element("#builds-filter") |> render_change(%{"ref" => "refs/pull/7/merge"})
    assert_patch(view, ~p"/applications/ledger/promotions?#{[ref: "refs/pull/7/merge"]}")

    assert has_element?(view, "#build-#{pull.id}")
    refute has_element?(view, "#build-#{main.id}")
    assert has_element?(view, "#build-source-#{pull.id}", "pull request #7")

    # The pull request GitHub's token named links to it on GitHub; a branch does not.
    assert has_element?(
             view,
             "#build-source-#{pull.id} a[href='https://github.com/EmpoweredHouse/ledger/pull/7']",
             "pull request #7"
           )

    # A ref no build has: the filter is there, so the empty state points to it.
    {:ok, view, _html} =
      live(c.conn, ~p"/applications/ledger/promotions?#{[ref: "refs/heads/gone"]}")

    assert has_element?(view, "#builds-filter")
    assert has_element?(view, "#no-builds", "Select another ref, or All refs.")
  end

  # #2779: once CI has registered a build, the Overview and the tab Promotions open with it, and
  # with the one action that takes it further; a pull request's build goes to its own preview.
  test "leads from the newest build that is not of a pull request to its deploy page", c do
    now = DateTime.utc_now()

    build!(c, run(40), %{"title" => "Shelve a book"},
      registered_at: DateTime.add(now, -2, :minute)
    )

    newest = build!(c, run(41), %{"title" => "Lend a book for longer"}, registered_at: now)
    build!(c, run(42, "refs/pull/7/merge"), %{}, registered_at: DateTime.add(now, 1, :minute))

    for path <- [~p"/applications/ledger", ~p"/applications/ledger/promotions"] do
      {:ok, view, _html} = live(c.conn, path)

      assert has_element?(view, "#next-step", "Lend a book for longer")
      assert has_element?(view, "#next-step-said", "It runs in no environment yet.")

      assert has_element?(
               view,
               "#next-step-deploy[href='/applications/ledger/promotions/deploy?build=#{newest.id}']"
             )
    end
  end

  test "leads to the deploy page for a build, which previews it there and then deploys it", c do
    build = build!(c, run(41), %{"title" => "Lend a book for longer"})
    production = environment_fixture(%{type: "production"})
    elsewhere = environment_fixture()

    {:ok, view, _html} = live(c.conn, ~p"/applications/ledger/promotions")

    assert has_element?(
             view,
             "#deploy-build-#{build.id}[href='/applications/ledger/promotions/deploy?build=#{build.id}']"
           )

    {:ok, deploy, _html} =
      live(c.conn, ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: build.id]}")

    # The build in place of the image and the manifest, and only the application's own
    # ephemeral environments to choose from.
    assert has_element?(deploy, "#deploy-build", "Lend a book for longer")
    refute has_element?(deploy, "#deploy-upload")
    refute has_element?(deploy, "textarea")
    assert has_element?(deploy, "#deploy-form option[value='#{c.try.name}']")
    refute has_element?(deploy, "#deploy-form option[value='#{production.name}']")
    refute has_element?(deploy, "#deploy-form option[value='#{elsewhere.name}']")

    deploy
    |> form("#deploy-form", %{"deployment" => %{"environment" => c.try.name}})
    |> render_submit()

    assert has_element?(deploy, "#deploy-preview")
    assert has_element?(deploy, "#deploy-image", @image)
    refute Repo.exists?(Deployment)

    deploy |> element("#confirm-deploy") |> render_click()
    assert_redirect(deploy, ~p"/applications/ledger/environments/#{c.try.name}")

    assert %Deployment{build_id: build_id} =
             Repo.one!(from d in Deployment, where: d.environment_id == ^c.try.id)

    assert build_id == build.id
  end

  # #2048: a build's assistant document that opens what the deployment in force hides needs
  # ehos.application.register, and its preview says so before it is confirmed.
  test "says that a build's assistant document needs ehos.application.register", c do
    {:ok, _in_force} =
      Deployments.deploy(Scope.for_person(c.administrator), c.try, @image, File.read!(@v2), [])

    document =
      AssistantFixtures.document([
        {"ledger.flag_entry", "command"},
        {"ledger.record_entry", "command"}
      ])

    kept = Assistants.keep(c.application.id, %{document: document, digest: "sha256:opens"})
    build = build!(c, run(44), %{}, assistant_document_id: kept)

    {:ok, deploy, _html} =
      live(c.conn, ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: build.id]}")

    deploy
    |> form("#deploy-form", %{"deployment" => %{"environment" => c.try.name}})
    |> render_submit()

    assert has_element?(
             deploy,
             "#deploy-register-needed",
             "ledger.flag_entry, ledger.record_entry"
           )

    # The environment's binding removed since: the deployment is refused, and the new preview
    # still reads the build's assistant document.
    Repo.delete_all(from b in Ehos.Resources.Binding, where: b.environment_id == ^c.try.id)
    deploy |> element("#confirm-deploy") |> render_click()

    assert has_element?(deploy, "#deploy-refusals")
    assert has_element?(deploy, "#deploy-register-needed", "ledger.record_entry")
  end

  # #2259: what the preview said the build's assistant document opens is what it opens: another
  # document in force by the confirmation refuses it.
  test "asks for a new preview when the assistant document in force changed after it", c do
    flag = [{"ledger.flag_entry", "command"}]
    admin = Scope.for_person(c.administrator)
    v2 = File.read!(@v2)

    {:ok, _in_force} =
      Deployments.deploy(admin, c.try, @image, v2, assistant: AssistantFixtures.bytes(flag))

    kept =
      Assistants.keep(c.application.id, %{
        document: AssistantFixtures.document(flag),
        digest: "sha256:flag"
      })

    build = build!(c, run(45), %{}, assistant_document_id: kept)

    {:ok, deploy, _html} =
      live(c.conn, ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: build.id]}")

    deploy
    |> form("#deploy-form", %{"deployment" => %{"environment" => c.try.name}})
    |> render_submit()

    refute has_element?(deploy, "#deploy-register-needed")

    # Another deployment of the same manifest closes the capability meanwhile.
    {:ok, _closed} = Deployments.deploy(admin, c.try, @image, v2, [])
    deploy |> element("#confirm-deploy") |> render_click()

    assert has_element?(deploy, "#deploy-refused", "assistant document in force")
    refute Repo.exists?(from d in Deployment, where: d.build_id == ^build.id)
  end

  # #2466: the document in force is the preview's again, but the deployment that closed the
  # capability is in force again if the newer one fails.
  test "asks for a new preview when a deployment decided after it carries another document", c do
    flag = [{"ledger.flag_entry", "command"}]
    admin = Scope.for_person(c.administrator)
    v2 = File.read!(@v2)
    bytes = AssistantFixtures.bytes(flag)

    {:ok, _in_force} = Deployments.deploy(admin, c.try, @image, v2, assistant: bytes)

    kept =
      Assistants.keep(c.application.id, %{
        document: AssistantFixtures.document(flag),
        digest: "sha256:flag"
      })

    build = build!(c, run(46), %{}, assistant_document_id: kept)

    {:ok, deploy, _html} =
      live(c.conn, ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: build.id]}")

    deploy
    |> form("#deploy-form", %{"deployment" => %{"environment" => c.try.name}})
    |> render_submit()

    {:ok, _closed} = Deployments.deploy(admin, c.try, @image, v2, [])
    {:ok, _opened_again} = Deployments.deploy(admin, c.try, @image, v2, assistant: bytes)
    deploy |> element("#confirm-deploy") |> render_click()

    assert has_element?(deploy, "#deploy-refused", "assistant document in force")
    refute Repo.exists?(from d in Deployment, where: d.build_id == ^build.id)
  end

  # #1255: a name is free again once its environment is removed; the tab removes the one it showed.
  test "removes no environment made since under the name of the one it showed", c do
    mock_delete_environment()
    build = build!(c, run(43))

    {:ok, deploy, _html} =
      live(c.conn, ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: build.id]}")

    deploy
    |> form("#deploy-form", %{"deployment" => %{"environment" => c.try.name}})
    |> render_submit()

    deploy |> element("#confirm-deploy") |> render_click()

    {:ok, view, _html} = live(c.conn, ~p"/applications/ledger/promotions")
    view |> element("#remove-build-#{build.id}-#{c.try.name}") |> render_click()

    # Meanwhile it is removed, and another of its name made.
    {:ok, _} =
      Ehos.EnvironmentLifecycle.remove(Scope.for_person(c.administrator), c.try, c.try.name)

    again = ephemeral!(c.administrator, c.application, c.try.name)

    view |> form("#remove-#{c.try.name}", remove: %{confirm: c.try.name}) |> render_submit()

    assert has_element?(view, "#flash-error", "That environment no longer exists.")
    assert Ehos.Environments.get_environment_by_name(c.try.name).id == again.id

    # The tabs read again hold the new one; the confirmation of the one gone closes, and the same
    # removal sent again removes nothing.
    refute has_element?(view, "#remove-#{c.try.name}")

    render_submit(view, "remove_environment", %{
      "name" => c.try.name,
      "remove" => %{"confirm" => c.try.name}
    })

    assert Ehos.Environments.get_environment_by_name(c.try.name).id == again.id
  end

  # #1221: a build that runs in an ephemeral environment offers to remove it, not to deploy again.
  test "offers to remove the ephemeral environment a build runs in, in place of deploying it",
       c do
    mock_delete_environment()
    build = build!(c, run(41))

    {:ok, deploy, _html} =
      live(c.conn, ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: build.id]}")

    deploy
    |> form("#deploy-form", %{"deployment" => %{"environment" => c.try.name}})
    |> render_submit()

    deploy |> element("#confirm-deploy") |> render_click()
    other = build!(c, run(42))

    {:ok, view, _html} = live(c.conn, ~p"/applications/ledger/promotions")
    remove = "#remove-build-#{build.id}-#{c.try.name}"

    assert has_element?(view, "#build-running-#{build.id}", c.try.name)
    refute has_element?(view, "#deploy-build-#{build.id}")
    assert has_element?(view, remove, "Remove #{c.try.name}")
    # Each action of a row is in its one menu.
    assert has_element?(view, "#actions-build-#{build.id}-menu[popover] #{remove}")
    # A build that runs nowhere is still deployed from here.
    assert has_element?(view, "#deploy-build-#{other.id}")

    # Nothing opens for an environment that is not the application's to remove here.
    render_click(view, "choose_removal", %{"name" => "production"})
    refute has_element?(view, "#removing")

    # Nor is one removed from here that the tab does not offer, even by a crafted event.
    elsewhere = environment_fixture()

    render_submit(view, "remove_environment", %{
      "name" => elsewhere.name,
      "remove" => %{"confirm" => elsewhere.name}
    })

    assert has_element?(view, "#flash-error", "That environment no longer exists.")
    assert Ehos.Environments.get_environment_by_name(elsewhere.name)

    view |> element(remove) |> render_click()
    assert has_element?(view, "#removing #remove-#{c.try.name}")

    # A wrong name is said under the field, and the confirmation stays open.
    view |> form("#remove-#{c.try.name}", remove: %{confirm: "try"}) |> render_submit()

    assert has_element?(
             view,
             "#removing #remove-#{c.try.name}-confirm-errors",
             "Type the environment's name to remove it."
           )

    # Opened again after Cancel, the field says nothing of the name typed before.
    view |> element("#removing-cancel") |> render_click()
    view |> element(remove) |> render_click()
    refute has_element?(view, "#remove-#{c.try.name}-confirm-errors")

    view |> form("#remove-#{c.try.name}", remove: %{confirm: c.try.name}) |> render_submit()

    {path, flash} = assert_redirect(view)
    assert path == ~p"/applications/ledger/promotions"
    assert flash["info"] =~ "You removed the environment #{c.try.name}."
    assert Ehos.Environments.get_environment_by_name(c.try.name) == nil
  end

  # An environment removed elsewhere while the tab is open is offered no more once a removal is
  # refused, and its build offers Deploy again.
  test "offers Deploy again for a build whose environment was removed elsewhere", c do
    mock_delete_environment()
    build = build!(c, run(41))

    {:ok, deploy, _html} =
      live(c.conn, ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: build.id]}")

    deploy
    |> form("#deploy-form", %{"deployment" => %{"environment" => c.try.name}})
    |> render_submit()

    deploy |> element("#confirm-deploy") |> render_click()

    {:ok, view, _html} = live(c.conn, ~p"/applications/ledger/promotions")
    view |> element("#remove-build-#{build.id}-#{c.try.name}") |> render_click()

    {:ok, _removed} =
      Ehos.EnvironmentLifecycle.remove(Scope.for_person(c.administrator), c.try, c.try.name)

    view |> form("#remove-#{c.try.name}", remove: %{confirm: c.try.name}) |> render_submit()

    assert has_element?(view, "#flash-error")
    refute has_element?(view, "#removing")
    refute has_element?(view, "#remove-build-#{build.id}-#{c.try.name}")
    assert has_element?(view, "#deploy-build-#{build.id}")
  end

  test "goes back to the builds when the build is removed between its preview and its deployment",
       c do
    build = build!(c, run(41))

    {:ok, deploy, _html} =
      live(c.conn, ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: build.id]}")

    deploy
    |> form("#deploy-form", %{"deployment" => %{"environment" => c.try.name}})
    |> render_submit()

    assert has_element?(deploy, "#confirm-deploy")

    Repo.delete_all(
      from l in "build_graph_documents", where: l.build_id == type(^build.id, :binary_id)
    )

    Repo.delete!(build)

    deploy |> element("#confirm-deploy") |> render_click()

    {path, flash} = assert_redirect(deploy)
    assert path == ~p"/applications/ledger/promotions"
    assert flash["error"] =~ "The build no longer exists"
    refute Repo.exists?(Deployment)
  end

  test "keeps a build's deploy page to its own manifest and its own environments", c do
    build = build!(c, run(41), %{"commits" => [%{"commit" => @commit, "title" => "Earlier"}]})
    production = environment_fixture(%{type: "production"})

    {:ok, deploy, _html} =
      live(
        c.conn,
        ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: build.id, environment: production.name]}"
      )

    # The production the address named is not chosen; the stated commits are not shown here.
    refute has_element?(deploy, "#deploy-form option[value='#{production.name}']")
    refute has_element?(deploy, "#deploy-build", "Earlier")

    # An upload beside a build is not what would be deployed.
    assert render_hook(deploy, "preview-upload", %{}) =~ "A build has its own manifest"
    refute has_element?(deploy, "#deploy-preview")
  end

  test "offers a new environment where there is none, and says so to who may make none", c do
    build = build!(c, run(41))

    Repo.update_all(from(e in Environment, where: e.id == ^c.try.id),
      set: [removed_at: DateTime.utc_now(:second)]
    )

    {:ok, deploy, _html} =
      live(c.conn, ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: build.id]}")

    # D-156: whoever may make one of ledger's is offered a new one, chosen first.
    assert has_element?(deploy, "#deploy-form option[value=':new'][selected]")
    assert has_element?(deploy, "#preview-pasted", "Create environment and preview")
    refute has_element?(deploy, "#no-environments")

    # Someone who deploys ledger only in production may make none.
    production = environment_fixture(%{type: "production"})
    deployer = person_fixture()

    bind_role(
      deployer,
      "ehos.application_administrator",
      {:application, c.application.id, production.id}
    )

    {:ok, deploy, _html} =
      live(
        log_in_person(build_conn(), deployer),
        ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: build.id]}"
      )

    assert has_element?(
             deploy,
             "#no-environments",
             "ledger has no ephemeral environment that you can deploy to"
           )

    refute has_element?(deploy, "#deploy-form")
  end

  test "refuses the deploy page a build of another application, or one the person may not read",
       c do
    other = submit_manifest!(c.administrator, rename_manifest(manifest_fixture(), "elsewhere"))

    theirs =
      build!(c, run(41))
      |> Ecto.Changeset.change(application_id: other.application_id)
      |> Repo.update!()

    assert {:error, {:redirect, %{to: "/deploy", flash: %{"error" => error}}}} =
             live(c.conn, ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: theirs.id]}")

    assert error == "The build does not exist, or you cannot read the builds of this application."

    assert {:error, {:redirect, %{to: "/deploy"}}} =
             live(c.conn, ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: "not-an-id"]}")
  end

  test "offers no deployment to someone who may deploy in none of its ephemeral environments",
       c do
    build = build!(c, run(41))
    reader = person_fixture()

    bind_role(
      reader,
      "ehos.application_administrator",
      {:application, c.application.id, environment_fixture().id}
    )

    {:ok, view, _html} =
      live(log_in_person(build_conn(), reader), ~p"/applications/ledger/promotions")

    assert has_element?(view, "#build-#{build.id}")
    refute has_element?(view, "#deploy-build-#{build.id}")
    # A row with nothing the reader may do there has no menu of actions, and no card of its step.
    refute has_element?(view, "#actions-build-#{build.id}")
    refute has_element?(view, "#next-step")
  end

  test "shows a ref's format characters as code points, and a stated joiner as written", c do
    override = "refs/heads/\u202Emain"
    build = build!(c, run(41, override), %{"title" => "Fix 👩\u200D💻 tools"})

    {:ok, view, _html} = live(c.conn, ~p"/applications/ledger/promotions")

    assert has_element?(view, "#build-source-#{build.id}", "<U+202E>main")
    assert has_element?(view, "#builds-filter option", "refs/heads/<U+202E>main")
    assert has_element?(view, "#builds-filter option[value='']", "All refs")
    # Applied nowhere it is read: only the filter's value, which names the ref, holds it.
    refute view |> element("#builds-list") |> render() =~ "\u202E"
    refute view |> element("#builds-filter option[value='#{override}']") |> render() =~ ">\u202E"
    assert has_element?(view, "#build-source-#{build.id}-stated bdi", "Fix 👩\u200D💻 tools")
  end

  test "shows a variation selector after a ref as its code point (D-220)", c do
    build = build!(c, run(41, "refs/heads/main\uFE00"), %{})

    {:ok, view, _html} = live(c.conn, ~p"/applications/ledger/promotions")

    assert has_element?(view, "#build-source-#{build.id}", "main<U+FE00>")
    refute view |> element("#builds-list") |> render() =~ "\uFE00"
  end

  test "says there is no build yet, and none of a ref, with its format characters shown", c do
    {:ok, view, _html} = live(c.conn, ~p"/applications/ledger/promotions")

    assert has_element?(
             view,
             "#no-builds",
             "A version shows here when the pipeline of ledger, or"
           )

    refute has_element?(view, "#builds-filter")

    {:ok, view, _html} =
      live(c.conn, ~p"/applications/ledger/promotions?#{[ref: "refs/heads/\u202Emain"]}")

    assert has_element?(view, "#no-builds", "No builds from refs/heads/<U+202E>main")
    # With no build at all, there is no filter to point to.
    refute has_element?(view, "#builds-filter")
    refute has_element?(view, "#no-builds", "Select another ref")
  end

  # D-235: one row for each build, with a line for each ephemeral environment it runs in.
  describe "the versions" do
    # A build of the application deployed to `environment` from its deploy page, active there.
    defp candidate!(c, build, environment) do
      {:ok, deploy, _html} =
        live(c.conn, ~p"/applications/#{"ledger"}/promotions/deploy?#{[build: build.id]}")

      deploy
      |> form("#deploy-form", %{"deployment" => %{"environment" => environment.name}})
      |> render_submit()

      deploy |> element("#confirm-deploy") |> render_click()

      deployment =
        Repo.one!(
          from d in Deployment,
            where: d.build_id == ^build.id and d.environment_id == ^environment.id
        )

      Repo.update_all(from(d in Deployment, where: d.id == ^deployment.id), set: [state: :active])
      Repo.reload!(deployment)
    end

    # `n` builds registered after every other, which push the older ones out of the newest 50.
    defp newer_builds!(c, n) do
      for i <- 1..n do
        build!(c, run(1000 + i), %{}, registered_at: DateTime.add(DateTime.utc_now(), i, :second))
      end
    end

    test "a build and its candidates are one row, with a line for each environment, however old",
         c do
      build = build!(c, run(41))

      other =
        ephemeral!(c.administrator, c.application, "try-#{System.unique_integer([:positive])}")

      candidate!(c, build, c.try)
      candidate!(c, build, other)
      newer_builds!(c, 50)

      {:ok, view, _html} = live(c.conn, ~p"/applications/ledger/promotions")

      page = view |> render() |> LazyHTML.from_document()
      assert page |> LazyHTML.query("#builds-list > tbody#build-#{build.id}") |> Enum.count() == 1
      assert page |> LazyHTML.query("#builds-list > tbody[id^='build-']") |> Enum.count() == 51
      assert has_element?(view, "#build-running-#{build.id}", "Candidate in")
      assert has_element?(view, "#remove-build-#{build.id}-#{c.try.name}")
      assert has_element?(view, "#remove-build-#{build.id}-#{other.name}")
      refute has_element?(view, "#deploy-build-#{build.id}")
    end

    test "a deployment that is starting offers its removal, and no promotion", c do
      production = environment_fixture(%{type: "production"})
      build = build!(c, run(41))
      deployment = candidate!(c, build, c.try)

      Repo.update_all(from(d in Deployment, where: d.id == ^deployment.id),
        set: [state: :pending]
      )

      {:ok, view, _html} = live(c.conn, ~p"/applications/ledger/promotions")

      assert has_element?(view, "#build-running-#{build.id}", "Deploying to")
      assert has_element?(view, "#remove-build-#{build.id}-#{c.try.name}")
      refute has_element?(view, "#deploy-build-#{build.id}")
      refute has_element?(view, "#promote-#{deployment.id}-#{production.name}")

      Repo.update_all(from(d in Deployment, where: d.id == ^deployment.id), set: [state: :active])
      {:ok, view, _html} = live(c.conn, ~p"/applications/ledger/promotions")
      assert has_element?(view, "#promote-#{deployment.id}-#{production.name}")
    end

    test "a candidate deployed by hand has a row of its own, under All refs alone", c do
      build!(c, run(41))

      {:ok, by_hand} =
        Deployments.deploy(Scope.for_person(c.administrator), c.try, @image, File.read!(@v2))

      Repo.update_all(from(d in Deployment, where: d.id == ^by_hand.id), set: [state: :active])

      {:ok, view, _html} = live(c.conn, ~p"/applications/ledger/promotions")
      assert has_element?(view, "#candidate-#{by_hand.id}", "Deployed by hand, with no build")
      assert has_element?(view, "#candidate-step-#{by_hand.id}", c.try.name)

      {:ok, view, _html} =
        live(c.conn, ~p"/applications/ledger/promotions?#{[ref: "refs/heads/main"]}")

      refute has_element?(view, "#candidate-#{by_hand.id}")
    end

    test "a person who only approves sees each row, and no button to act", c do
      production = environment_fixture(%{type: "production"})
      build = build!(c, run(41))
      deployment = candidate!(c, build, c.try)
      owner = person_fixture()
      bind_role(owner, "ehos.process_owner", {:application, c.application.id})

      {:ok, view, _html} =
        build_conn() |> log_in_person(owner) |> live(~p"/applications/ledger/promotions")

      assert has_element?(view, "#build-#{build.id}")
      assert has_element?(view, "#build-running-#{build.id}", c.try.name)
      refute has_element?(view, "#promote-#{deployment.id}-#{production.name}")
      refute has_element?(view, "#remove-build-#{build.id}-#{c.try.name}")
      refute has_element?(view, "#deploy-build-#{build.id}")
      refute has_element?(view, "#deploy-by-hand")
    end

    test "an old build that runs in production is listed only for a person who acts there", c do
      production = environment_fixture(%{type: "production"})
      build = build!(c, run(41))
      candidate = candidate!(c, build, c.try)

      candidate
      |> Ecto.put_meta(state: :built)
      |> Map.merge(%{id: nil, environment_id: production.id, inserted_at: nil, promotion: nil})
      |> Repo.insert!()

      Repo.update_all(from(d in Deployment, where: d.id == ^candidate.id),
        set: [state: :superseded]
      )

      newer_builds!(c, 50)

      {:ok, view, _html} = live(c.conn, ~p"/applications/ledger/promotions")
      assert has_element?(view, "#in-production-build-#{build.id}-#{production.name}")

      assert has_element?(
               view,
               "#production-#{production.name} a[href='/applications/ledger/promotions#build-#{build.id}']"
             )

      assert has_element?(
               view,
               "#production-#{production.name}",
               c.administrator.email
             )

      # When it was deployed there says how long ago, and the time in full on hover.
      assert has_element?(view, "#production-#{production.name} time[title]")

      tester = person_fixture()

      bind_role(
        tester,
        "ehos.application_administrator",
        {:application, c.application.id, c.try.id}
      )

      {:ok, view, _html} =
        build_conn() |> log_in_person(tester) |> live(~p"/applications/ledger/promotions")

      refute has_element?(view, "#build-#{build.id}")
      assert has_element?(view, "#production-#{production.name}", "EHOS shows its state only")
    end

    test "an old build approved and starting in production is listed only for a person who acts there",
         c do
      production = environment_fixture(%{type: "production"})
      build = build!(c, run(41))
      candidate = candidate!(c, build, c.try)

      starting =
        candidate
        |> Ecto.put_meta(state: :built)
        |> Map.merge(%{id: nil, environment_id: production.id, inserted_at: nil, promotion: nil})
        |> Map.put(:state, :pending)
        |> Repo.insert!()

      promotion =
        Repo.insert!(%Promotion{
          application_id: c.application.id,
          candidate_id: candidate.id,
          environment_id: production.id,
          image: candidate.image,
          image_digest: candidate.image_digest,
          manifest_digest: candidate.manifest_digest,
          manifest_version_id: candidate.manifest_version_id,
          authority_digest: "sha256:" <> String.duplicate("0", 64),
          state: :approved,
          requested_by_id: candidate.deployed_by_id,
          decided_by_id: candidate.deployed_by_id,
          decided_at: DateTime.utc_now(),
          four_eyes: false,
          self_approved: true,
          deployment_id: starting.id
        })

      Repo.update_all(from(d in Deployment, where: d.id == ^candidate.id),
        set: [state: :superseded]
      )

      newer_builds!(c, 50)

      {:ok, view, _html} = live(c.conn, ~p"/applications/ledger/promotions")
      assert has_element?(view, "#approved-build-#{build.id}-#{production.name}")

      assert view
             |> element("#approved-build-#{build.id}-#{production.name}")
             |> render() =~ "/applications/ledger/promotions/#{promotion.id}"

      tester = person_fixture()

      bind_role(
        tester,
        "ehos.application_administrator",
        {:application, c.application.id, c.try.id}
      )

      {:ok, view, _html} =
        build_conn() |> log_in_person(tester) |> live(~p"/applications/ledger/promotions")

      refute has_element?(view, "#build-#{build.id}")
      refute has_element?(view, "#approved-build-#{build.id}-#{production.name}")
    end
  end

  defp mock_delete_environment,
    do: stub(Ehos.Environments.ClusterMock, :delete_environment, fn _name -> :ok end)
end
