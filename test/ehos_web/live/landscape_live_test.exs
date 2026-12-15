defmodule EhosWeb.LandscapeLiveTest do
  # D-123, #799: an environment's landscape page draws Ehos.Deployments.landscape_of_environment/2 with the
  # graph canvas for whoever may read it there, says beside it what it leaves out, and sends anyone
  # else away, recorded, as the API does.
  # #768: it makes ledger and billing, which other async tests make too; run alone, it adds to
  # nobody's deadlock.
  use EhosWeb.ConnCase, async: false

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.GraphDocumentFixtures
  import Ehos.ResourcesFixtures
  import Hammox
  import Phoenix.LiveViewTest
  import Ehos.ClusterMocks

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments.{SettingsImpl, SettingsMock}
  alias Ehos.Repo

  @moduletag evidence: "D-123"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))

    mock_apply_application_ok()

    mock_apply_deployment_ok()

    # The environment's page reads what the operator reports of it.
    mock_environment_status_not_found()

    c = %{administrator: administrator, admin: admin, target: target}
    ledger = deploy(c, "ledger", [ledger_graph()], :active)
    deploy(c, "billing", [graph_fixture("billing")], :active)
    deploy(c, "failing", [], :failed)

    Map.merge(c, %{ledger: ledger})
  end

  defp deploy(c, name, documents, state),
    do:
      deploy_manifest(
        c,
        @v2 |> File.read!() |> Jason.decode!() |> rename_manifest_v2(name),
        documents,
        state
      )

  defp deploy_manifest(c, manifest, documents, state) do
    {:ok, deployment} =
      Deployments.deploy(c.admin, c.target, @image, Jason.encode!(manifest), documents: documents)

    Repo.update_all(from(d in Deployment, where: d.id == ^deployment.id), set: [state: state])
    deployment
  end

  defp open(conn, person, environment, application \\ nil) do
    query =
      Enum.reject([environment: environment.name, application: application], &is_nil(elem(&1, 1)))

    live(log_in_person(conn, person), ~p"/landscape?#{query}")
  end

  # #1079: the page of the map, which picks the environment and may open at an application.
  # D-223: the page of an environment links to it, and the menu does not.
  describe "the page of the map" do
    test "goes to the one environment there is, and is not in the menu", c do
      assert {:error, {:live_redirect, %{to: to}}} =
               live(log_in_person(c.conn, c.administrator), ~p"/landscape")

      assert to == ~p"/landscape?#{[environment: c.target.name]}"

      {:ok, view, _html} = open(c.conn, c.administrator, c.target)
      refute has_element?(view, "#nav-landscape")
      refute has_element?(view, "#landscape-environment-form")
      assert has_element?(view, "#object-header h1", "The landscape of #{c.target.name}")
    end

    test "asks which environment, and draws the one chosen", c do
      other = environment_fixture()
      default_binding_fixture(other, resource_fixture(serves: :non_production))

      {:ok, view, _html} = live(log_in_person(c.conn, c.administrator), ~p"/landscape")

      assert has_element?(view, "#landscape-environment option[value='#{c.target.name}']")
      assert has_element?(view, "#landscape-choose")
      refute has_element?(view, "#landscape-canvas")

      view
      |> form("#landscape-environment-form", %{"environment" => c.target.name})
      |> render_change()

      assert_patch(view, ~p"/landscape?#{[environment: c.target.name]}")
      assert has_element?(view, "#landscape-canvas")
    end

    test "opens at the application it is given, its box selected", c do
      {:ok, view, _html} = open(c.conn, c.administrator, c.target, "ledger")

      assert has_element?(
               view,
               ~s(#landscape-canvas [data-ehg-group$="domain:Ledger.Domain"].is-selected)
             )

      assert has_element?(view, "#landscape-canvas .ehg-panel")
    end

    # #1079's review: a query naming no environment by text asks which, rather than crash.
    test "asks which environment for an environment that is not a name", c do
      other = environment_fixture()
      default_binding_fixture(other, resource_fixture(serves: :non_production))

      {:ok, view, _html} =
        live(log_in_person(c.conn, c.administrator), "/landscape?environment[]=#{c.target.name}")

      assert has_element?(view, "#landscape-choose")
    end

    test "sends the environment's old address to it, with the application it names", c do
      assert {:error, {:live_redirect, %{to: to}}} =
               live(
                 log_in_person(c.conn, c.administrator),
                 ~p"/environments/#{c.target.name}/landscape?#{[application: "ledger"]}"
               )

      assert to == ~p"/landscape?#{[environment: c.target.name, application: "ledger"]}"
    end

    test "opens with nothing selected at an application it does not draw", c do
      {:ok, view, _html} = open(c.conn, c.administrator, c.target, "nobody")

      assert has_element?(view, "#landscape-canvas")
      refute has_element?(view, "#landscape-canvas .is-selected")
    end

    test "names the page alone again when the choice goes back to none", c do
      other = environment_fixture()
      default_binding_fixture(other, resource_fixture(serves: :non_production))
      {:ok, view, _html} = open(c.conn, c.administrator, c.target)

      view |> form("#landscape-environment-form", %{"environment" => ""}) |> render_change()

      assert_patch(view, ~p"/landscape")
      refute page_title(view) =~ "Landscape of"
    end

    test "says so to a reader who may read the landscape of no environment", c do
      # Their one grant is on an environment since removed.
      gone = environment_fixture()
      reader = person_fixture()

      bind_role(
        reader,
        "ehos.application_administrator",
        {:application, c.ledger.application_id, gone.id}
      )

      Repo.update_all(from(e in Ehos.Environments.Environment, where: e.id == ^gone.id),
        set: [removed_at: DateTime.utc_now()]
      )

      {:ok, view, _html} = live(log_in_person(c.conn, reader), ~p"/landscape")

      assert has_element?(view, "#landscape-none")
      refute has_element?(view, "#landscape-environment-form")
    end
  end

  # D-41, D-137 as D-41 amends it: beside the picture, which events are in force and who reads
  # them, the readers the person may not see counted.
  @tag evidence: "D-41"
  test "lists the events in force and declared, their readers, and how many it hides", c do
    publisher =
      @v2
      |> File.read!()
      |> Jason.decode!()
      |> rename_manifest_v2("issuer")
      |> Map.put("schema", "ehos.manifest/v10")
      |> put_in(["offers", "publishes"], [
        %{"name" => "issuer.issued.v1", "fields" => [%{"name" => "id", "type" => "id"}]}
      ])

    issuer =
      deploy_manifest(c, publisher, [domain_graph("issuer", ["issuer.voided.v1"], [])], :active)

    # D-143: room for five applications, more than the chart's ephemeral quota has.
    room = %{"requests.cpu" => "8", "requests.memory" => "32Gi", "limits.memory" => "64Gi"}

    stub(SettingsMock, :ephemeral, fn ->
      Map.merge(SettingsImpl.ephemeral(), %{quota: room, ceiling: room})
    end)

    subscriber =
      @v2
      |> File.read!()
      |> Jason.decode!()
      |> rename_manifest_v2("granted-one")
      |> Map.put("schema", "ehos.manifest/v10")
      |> put_in(["needs", "subscribes"], [
        %{"name" => "issuer.issued.v1", "consumers" => ["granted-one.books:inbox:issued"]}
      ])

    deploy_manifest(c, subscriber, [], :active)

    person = person_fixture()
    bind_role(person, "ehos.application_administrator", {:application, issuer.application_id})
    {:ok, view, _html} = open(c.conn, person, c.target)

    assert has_element?(view, ~s|[id="landscape-event-issuer.issued.v1"][data-state="in_force"]|)
    assert has_element?(view, ~s|[id="landscape-event-issuer.voided.v1"][data-state="declared"]|)

    assert has_element?(view, ~s|[id="landscape-event-issuer.issued.v1-hidden"][data-count="1"]|)

    refute render(view) =~ "granted-one"

    {:ok, view, _html} = open(c.conn, c.administrator, c.target)

    assert has_element?(
             view,
             ~s|[id="landscape-event-issuer.issued.v1-reader-granted-one"][data-state="granted"]|
           )

    refute has_element?(view, ~s|[id="landscape-event-issuer.issued.v1-hidden"]|)
  end

  test "draws every application its reader sees, and links each to its page", c do
    {:ok, view, _html} = open(c.conn, c.administrator, c.target)

    assert has_element?(view, "#landscape-canvas")

    assert has_element?(
             view,
             "#landscape-drawn #landscape-application-ledger[href='/applications/ledger']"
           )

    assert has_element?(view, "#landscape-drawn #landscape-application-billing")
    assert has_element?(view, "#landscape-no-active #landscape-application-failing")
    refute has_element?(view, "#landscape-empty")
    refute has_element?(view, "#landscape-hidden")

    # Names are listed as a sentence lists them: no space before a comma.
    drawn =
      view
      |> element("#landscape-drawn")
      |> render()
      |> LazyHTML.from_fragment()
      |> LazyHTML.text()
      |> String.split()
      |> Enum.join(" ")

    assert drawn == "Drawn applications: billing, ledger"
  end

  test "draws for a reader bound on one application its box, and of another only a name it hears",
       c do
    reader = person_fixture()
    bind_role(reader, "ehos.application_administrator", {:application, c.ledger.application_id})

    {:ok, view, _html} = open(c.conn, reader, c.target)

    assert has_element?(view, "#landscape-application-ledger")
    refute has_element?(view, "#landscape-application-billing")
    refute has_element?(view, "#landscape-no-active")

    said = view |> render() |> String.replace("billing.invoice.issued.v1", "")
    refute said =~ "billing"
    refute said =~ "failing"

    # D-137: billing runs here and is counted; failing has no active deployment, so it is not.
    hidden = view |> element("#landscape-hidden") |> render()
    assert hidden =~ "You cannot see 1 application that runs here"
    assert hidden =~ "for a role on it."
    refute hidden =~ "role on them"
    assert has_element?(view, "#landscape-hidden #landscape-hidden-roles[href='/account/roles']")
  end

  test "says how many it leaves out beside the one box nothing describes it draws for its reader",
       c do
    elsewhere = deploy(c, "nodocs", [], :active)
    reader = person_fixture()
    bind_role(reader, "ehos.application_administrator", {:application, elsewhere.application_id})

    {:ok, view, _html} = open(c.conn, reader, c.target)

    # #1078: its deployment sent no graph documents, so its box is the one nothing describes.
    assert has_element?(view, ~s(#landscape-canvas [data-ehg-group="0/application:nodocs"]))
    hidden = view |> element("#landscape-hidden") |> render()
    assert hidden =~ "You cannot see 2 applications that run here"
    assert hidden =~ "for a role on them."
    refute hidden =~ "role on it."
  end

  test "sends away, recorded, a reader who may see nothing there", c do
    # Bound on ledger in another environment alone: nothing of this one is theirs to see.
    elsewhere = environment_fixture()
    stranger = person_fixture()

    bind_role(
      stranger,
      "ehos.application_administrator",
      {:application, c.ledger.application_id, elsewhere.id}
    )

    assert {:error, {:redirect, %{to: "/", flash: %{"error" => message}}}} =
             open(c.conn, stranger, c.target)

    assert message =~ "You cannot read the landscape of"

    assert [%Event{details: %{"environment" => name}}] =
             Repo.all(
               from e in Event, where: e.action == "deployment.read" and e.outcome == :refused
             )

    assert name == c.target.name
  end

  test "draws an application that publishes and subscribes to nothing as its box", c do
    quiet = environment_fixture()
    default_binding_fixture(quiet, resource_fixture(serves: :non_production))
    deploy(%{c | target: quiet}, "lending", [graph_fixture("lending")], :active)

    {:ok, view, _html} = open(c.conn, c.administrator, quiet)

    assert has_element?(view, "#landscape-canvas [data-ehg-group]")
    assert has_element?(view, "#landscape-drawn #landscape-application-lending")
    refute has_element?(view, "#landscape-empty")
  end

  # #1078: on the picture, as a box nothing describes, which leads to the application's page.
  test "draws an application whose active deployment sent no graph documents as its box", c do
    quiet = environment_fixture()
    default_binding_fixture(quiet, resource_fixture(serves: :non_production))
    deploy(%{c | target: quiet}, "lending", [graph_fixture("lending")], :active)
    deploy(%{c | target: quiet}, "nodocs", [], :active)

    {:ok, view, _html} = open(c.conn, c.administrator, quiet)

    box = ~s(#landscape-canvas [data-kind="application"][data-ehg-group="1/application:nodocs"])
    assert has_element?(view, box)
    assert has_element?(view, "#landscape-drawn #landscape-application-nodocs")

    # ehos_contract#488: both boxes lead to a page here, and say so before they are selected.
    assert has_element?(view, "#{box}.leads .ehg-group-mark")

    assert has_element?(
             view,
             ~s(#landscape-canvas [data-ehg-group$="domain:Lending.Domain"].leads)
           )

    refute has_element?(view, "#landscape-no-documents")

    view |> element("#{box} button.ehg-group-title") |> render_click()
    assert has_element?(view, ~s(#landscape-canvas a.ehg-open[href="/applications/nodocs"]))
  end

  # #1078: a version this EHOS does not read is why its box is one nothing describes, and the
  # sentence beside the picture says so, rather than that it sent documents the picture lacks.
  test "says why an application that sent only an unread version has a box nothing describes",
       c do
    quiet = environment_fixture()
    default_binding_fixture(quiet, resource_fixture(serves: :non_production))
    deploy(%{c | target: quiet}, "unread", [ledger_graph_of_version(2)], :active)
    deploy(%{c | target: quiet}, "ledger", [ledger_graph(), ledger_graph_of_version(2)], :active)

    {:ok, view, _html} = open(c.conn, c.administrator, quiet)

    assert has_element?(view, ~s(#landscape-canvas [data-ehg-group$="/application:unread"]))
    assert view |> element("#landscape-unread-unread") |> render() =~ "so its box shows no domain"
    refute view |> element("#landscape-unread-ledger") |> render() =~ "so its box shows no domain"
  end

  test "says so when nothing is drawn", c do
    empty = environment_fixture()
    {:ok, view, _html} = open(c.conn, c.administrator, empty)

    assert has_element?(view, "#landscape-empty")
    refute has_element?(view, "#landscape-canvas")
  end

  # The console serves its pages under `default-src 'self'` (step 1, #691).
  test "draws nothing the content security policy forbids", c do
    {:ok, view, _html} = open(c.conn, c.administrator, c.target)
    document = view |> element("#landscape") |> render() |> LazyHTML.from_fragment()

    assert document |> LazyHTML.query("[style]") |> Enum.to_list() == []
    assert document |> LazyHTML.query("script, style") |> Enum.to_list() == []
    assert document |> LazyHTML.query("[phx-hook=EhosContractGraph]") |> Enum.count() == 1
  end

  test "is offered on the environment's page and on the application's tab there", c do
    {:ok, environment, _html} =
      live(
        log_in_person(c.conn, c.administrator),
        ~p"/installation/environments/#{c.target.name}"
      )

    assert has_element?(
             environment,
             "#environment-landscape[href='#{~p"/landscape?#{[environment: c.target.name]}"}']"
           )

    {:ok, application, _html} =
      live(
        log_in_person(c.conn, c.administrator),
        ~p"/applications/ledger/environments/#{c.target.name}"
      )

    at_ledger = ~p"/landscape?#{[environment: c.target.name, application: "ledger"]}"
    assert has_element?(application, "#environment-landscape[href='#{at_ledger}']")
    refute has_element?(application, "#environment-landscape-undescribed")
  end

  # #1079: the tab says why its box is one nothing describes, and how a deployment describes it.
  test "says on the application's tab that its deployment there sent no graph documents", c do
    deploy(c, "nodocs", [], :active)

    {:ok, application, _html} =
      live(
        log_in_person(c.conn, c.administrator),
        ~p"/applications/nodocs/environments/#{c.target.name}"
      )

    note = application |> element("#environment-landscape-undescribed") |> render()
    assert note =~ "no graph documents"
    assert note =~ "--graph"
  end

  # #1079's review: the note speaks of the deployment the landscape draws from, its latest active one.
  test "says nothing of a box on the tab of a deployment the landscape does not draw yet", c do
    deploy(c, "pending", [], :pending)

    {:ok, application, _html} =
      live(
        log_in_person(c.conn, c.administrator),
        ~p"/applications/pending/environments/#{c.target.name}"
      )

    assert has_element?(application, "#environment-landscape")
    refute has_element?(application, "#environment-landscape-undescribed")
  end

  test "speaks on the tab of the latest active deployment, as the landscape draws from", c do
    deploy(c, "twice", [], :active)
    deploy(c, "twice", [domain_graph("twice", [], [])], :active)

    {:ok, application, _html} =
      live(
        log_in_person(c.conn, c.administrator),
        ~p"/applications/twice/environments/#{c.target.name}"
      )

    assert has_element?(application, "#environment-landscape")
    refute has_element?(application, "#environment-landscape-undescribed")
  end

  test "says on the tab that its deployment sent only a version this EHOS does not read", c do
    deploy(c, "unread", [ledger_graph_of_version(2)], :active)

    {:ok, application, _html} =
      live(
        log_in_person(c.conn, c.administrator),
        ~p"/applications/unread/environments/#{c.target.name}"
      )

    note = application |> element("#environment-landscape-undescribed") |> render()
    assert note =~ "version 2"
    refute note =~ "--graph"
  end

  # #799's review: the static render and the connected mount both joined it.
  test "joins the landscape once the page is connected, not for the first render", c do
    html =
      c.conn
      |> log_in_person(c.administrator)
      |> get(~p"/landscape?#{[environment: c.target.name]}")
      |> html_response(200)

    document = LazyHTML.from_document(html)

    assert document |> LazyHTML.query("#landscape-loading") |> Enum.count() == 1
    assert document |> LazyHTML.query("#landscape-canvas") |> Enum.count() == 0
  end

  # #799's review: only the case where the link shows was tested.
  test "is not offered on the environment's page to someone it would not open for", c do
    elsewhere = environment_fixture()
    operator = person_fixture()

    bind_role(
      operator,
      "ehos.application_administrator",
      {:application, c.ledger.application_id, elsewhere.id}
    )

    {:ok, view, _html} =
      live(log_in_person(c.conn, operator), ~p"/installation/environments/#{c.target.name}")

    refute has_element?(view, "#environment-landscape")
  end
end
