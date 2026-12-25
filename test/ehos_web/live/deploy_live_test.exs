defmodule EhosWeb.DeployLiveTest do
  # D-52 and D-53 in the console: an image by digest and its manifest, previewed, then deployed.
  use EhosWeb.ConnCase, async: true, group: :ledger_application

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Hammox
  import Ehos.ClusterMocks

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Deployments.{ClusterMock, Deployment}
  alias Ehos.EnvironmentLifecycle
  alias Ehos.Environments.Templates
  alias Ehos.Repo
  alias Ehos.Resources

  @moduletag evidence: "D-52"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))

    %{
      conn: log_in_person(conn, administrator),
      admin: Scope.for_person(administrator),
      target: target
    }
  end

  defp v2, do: File.read!(@v2)

  defp preview(view, environment, fields) do
    view
    |> form("#deploy-form", deployment: Map.merge(%{environment: environment.name}, fields))
    |> render_submit()
  end

  test "is refused to someone who may deploy nowhere, and recorded", %{conn: conn} do
    conn = log_in_person(conn, person_fixture())

    assert {:error, {:redirect, %{to: "/", flash: %{"error" => error}}}} = live(conn, ~p"/deploy")
    assert error =~ "ehos.application.deploy"

    assert Repo.get_by(Event, action: "page.open", capability: "ehos.application.deploy")
  end

  test "offers the environments a person may deploy to, the one named first", c do
    staging = environment_fixture()
    production = environment_fixture(%{type: "production"})
    {:ok, view, _html} = live(c.conn, ~p"/deploy?environment=#{staging.name}")

    # D-105: production is reached only by promotion, which the page says.
    refute has_element?(view, "#deploy-form option[value='#{production.name}']")
    assert has_element?(view, "#production-by-promotion")

    assert has_element?(view, "#deploy-form option[value='#{c.target.name}']")
    assert has_element?(view, "#deploy-form option[value='#{staging.name}'][selected]")
  end

  # D-230: an empty application names none, so the page keeps its address.
  test "with an empty application is the page that names no application", c do
    {:ok, view, _html} = live(c.conn, ~p"/deploy?application=")
    assert has_element?(view, "#deploy-form option[value='#{c.target.name}']")
  end

  # #2399: an application's Deploy offers what that application may be deployed to, and chooses none.
  test "for one application offers its own and the shared environments, and chooses none", c do
    {:ok, _version, :created} = Applications.submit_manifest(c.admin, v2())
    other = "other#{System.unique_integer([:positive])}"

    {:ok, _version, :created} =
      Applications.submit_manifest(
        c.admin,
        v2() |> Jason.decode!() |> rename_manifest_v2(other) |> Jason.encode!()
      )

    template = template!(c)
    own = preview_environment!(c, "ledger", template)
    others = preview_environment!(c, other, template)

    {:ok, view, _html} = live(c.conn, ~p"/applications/ledger/promotions/deploy")

    assert has_element?(view, "#deploy-form option[value='#{own.name}']")
    assert has_element?(view, "#deploy-form option[value='#{c.target.name}']")
    refute has_element?(view, "#deploy-form option[value='#{others.name}']")
    refute has_element?(view, "#deploy-form option[selected]")

    {:ok, view, _html} =
      live(c.conn, ~p"/applications/ledger/promotions/deploy?environment=#{own.name}")

    assert has_element?(view, "#deploy-form option[value='#{own.name}'][selected]")

    # Another application's preview, named by the address, is neither offered nor chosen.
    {:ok, view, _html} =
      live(c.conn, ~p"/applications/ledger/promotions/deploy?environment=#{others.name}")

    refute has_element?(view, "#deploy-form option[value='#{others.name}']")
    refute has_element?(view, "#deploy-form option[selected]")

    # A name EHOS does not know gets the environments of no application, as any other name would.
    {:ok, view, _html} = live(c.conn, ~p"/applications/nothing#{other}/promotions/deploy")
    assert has_element?(view, "#deploy-form option[value='#{c.target.name}']")
    refute has_element?(view, "#deploy-form option[value='#{own.name}']")
    refute has_element?(view, "#deploy-form option[value='#{others.name}']")
  end

  test "for one application with no environment to deploy to, says how to make one", c do
    {:ok, _version, :created} = Applications.submit_manifest(c.admin, v2())
    other = "other#{System.unique_integer([:positive])}"

    {:ok, _version, :created} =
      Applications.submit_manifest(
        c.admin,
        v2() |> Jason.decode!() |> rename_manifest_v2(other) |> Jason.encode!()
      )

    _others = preview_environment!(c, other, template!(c))
    Repo.update!(Ecto.Changeset.change(c.target, removed_at: DateTime.utc_now(:second)))

    {:ok, view, _html} = live(c.conn, ~p"/applications/ledger/promotions/deploy")

    refute has_element?(view, "#deploy-form")

    assert has_element?(
             view,
             "#no-environments",
             "deploy a build of ledger from its Promotions tab"
           )
  end

  test "for one application with no environment and none it can make, says whom to ask", c do
    {:ok, _version, :created} = Applications.submit_manifest(c.admin, v2())
    Repo.update!(Ecto.Changeset.change(c.target, removed_at: DateTime.utc_now(:second)))

    # No environment template: nothing to make one from. A name EHOS does not know reads the same.
    for name <- ["ledger", "nothing#{System.unique_integer([:positive])}"] do
      {:ok, view, _html} = live(c.conn, ~p"/applications/#{name}/promotions/deploy")

      assert has_element?(view, "#no-environments", "you cannot make one")
      refute has_element?(view, "#no-environments", "Builds tab")
    end
  end

  # D-237: before the confirm, as the deployment would be refused.
  @tag evidence: "D-237"
  test "refuses in the preview an image the installation does not run, naming why", c do
    stub(Ehos.Installation.SettingsMock, :allowed_image_prefixes, fn -> ["quay.io/acme/"] end)
    {:ok, view, _html} = live(c.conn, ~p"/deploy")

    preview(view, c.target, %{image: @image, manifest: v2()})

    refute has_element?(view, "#deploy-preview")

    assert has_element?(
             view,
             "#deploy-form",
             "This installation runs only images under quay.io/acme/."
           )
  end

  test "previews the deployment, then deploys what it showed", c do
    mock_apply_application_ok()
    mock_apply_deployment_ok()
    {:ok, view, _html} = live(c.conn, ~p"/deploy")

    preview(view, c.target, %{image: @image, manifest: v2()})

    assert has_element?(view, "#deploy-preview", "ledger")
    assert has_element?(view, "#deploy-new-application")
    assert has_element?(view, "#deploy-image", @image)
    assert has_element?(view, "#deploy-in-force", "none")
    assert has_element?(view, "#deploy-need-database", "schema ehos_ledger")
    # #177: what the deployment adds, by its labels.
    assert has_element?(
             view,
             ~s(#deploy-preview [data-capability="ledger.flag_entry"]),
             "Flag an entry"
           )

    refute has_element?(view, "#deploy-refusals")
    assert Repo.all(Deployment) == []

    {:ok, tab, _html} =
      view
      |> element("#confirm-deploy")
      |> render_click()
      |> follow_redirect(c.conn, ~p"/applications/ledger/environments/#{c.target.name}")

    assert has_element?(tab, "#flash-info", "activating")
    assert has_element?(tab, "#in-force-image", @image)
    assert [%Deployment{image: @image, state: :activating}] = Repo.all(Deployment)
  end

  # #177: a capability that becomes a command under the same name, which no diff of names shows,
  # and what a new role grants.
  test "says a capability that changes kind, as a warning, and what a new role grants", c do
    mock_apply_application_ok()
    mock_apply_deployment_ok()
    {:ok, _} = Deployments.deploy(c.admin, c.target, @image, v2())

    changed =
      v2()
      |> Jason.decode!()
      |> update_in(["offers", "capabilities", Access.at(0)], fn flag ->
        flag |> Map.delete("command") |> Map.put("query", "flag_entry")
      end)
      |> update_in(["offers", "roles"], fn roles ->
        roles ++
          [
            %{
              "name" => "ledger.reader",
              "label" => "Reader",
              "capabilities" => ["ledger.flag_entry"]
            }
          ]
      end)
      |> Jason.encode!()

    {:ok, view, _html} = live(c.conn, ~p"/deploy")
    preview(view, c.target, %{image: @image, manifest: changed})

    kind = ~s(#deploy-grants-changed .redescribed[data-name="ledger.flag_entry"])
    assert has_element?(view, kind <> ~s( .now), ~r/^\s*Flag an entry\s*$/)
    assert has_element?(view, kind <> ~s( .was-kind[data-kind="command"]))
    assert has_element?(view, kind <> ~s( .now-kind[data-kind="query"]))

    assert has_element?(
             view,
             ~s(#deploy-preview .role[data-role="ledger.reader"] [data-capability="ledger.flag_entry"]),
             "Flag an entry"
           )
  end

  # #722: clerk's rule, unchanged, names auditor, which grows: whoever is a clerk gives more.
  @tag evidence: "D-112"
  test "says who may grant a role that grows under a rule that does not change", c do
    mock_apply_application_ok()
    mock_apply_deployment_ok()

    ruled = fn auditor_capabilities ->
      v2()
      |> Jason.decode!()
      |> Map.merge(%{"schema" => "ehos.manifest/v5", "ehos_yaml" => "ehos.yaml/v1"})
      |> update_in(["offers", "roles"], fn roles ->
        Enum.map(roles, fn
          %{"name" => "ledger.clerk"} = clerk ->
            Map.put(clerk, "may_grant", ["ledger.auditor"])

          %{"name" => "ledger.auditor"} = auditor ->
            %{auditor | "capabilities" => auditor_capabilities}
        end)
      end)
      |> Jason.encode!()
    end

    {:ok, _} = Deployments.deploy(c.admin, c.target, @image, ruled.(["ledger.flag_entry"]))

    {:ok, view, _html} = live(c.conn, ~p"/deploy")

    preview(view, c.target, %{
      image: @image,
      manifest: ruled.(["ledger.flag_entry", "ledger.record_entry"])
    })

    refute has_element?(view, "#deploy-grants-widened")

    assert has_element?(
             view,
             ~s(#deploy-grantable-grown .grantable-change[data-role="ledger.auditor"]),
             ~r/ledger\.clerk\s+may grant\s+ledger\.auditor,\s+which\s+gains\s+ledger\.record_entry/
           )
  end

  # D-140: the review says what mail the deployment asks to send, which waits for an agreement.
  @tag evidence: "D-140"
  test "says the mail the deployment asks to send, and nothing for one that asks none", c do
    mock_apply_application_ok()
    mock_apply_deployment_ok()

    mailing = fn mail ->
      v2()
      |> Jason.decode!()
      |> Map.merge(%{"schema" => "ehos.manifest/v7", "ehos_yaml" => "ehos.yaml/v6"})
      |> then(&if(mail, do: put_in(&1, ["needs", "mail"], mail), else: &1))
      |> Jason.encode!()
    end

    {:ok, view, _html} = live(c.conn, ~p"/deploy")
    preview(view, c.target, %{image: @image, manifest: mailing.(nil)})
    refute has_element?(view, "#deploy-mail")

    {:ok, view, _html} = live(c.conn, ~p"/deploy")

    preview(view, c.target, %{
      image: @image,
      manifest:
        mailing.(%{"level" => "external", "reply_domains" => ~w(b.example.org a.example.org)})
    })

    notice = view |> element("#deploy-mail") |> render()
    assert notice =~ "to any address, with replies to a.example.org, b.example.org"
    assert notice =~ "must agree in #{c.target.name}, on the Installation page"
    assert notice =~ "sends only what that mail agreement allows"
  end

  # D-143: the review says what the containers ask for, or that they take the defaults, and whether
  # the environment has room for it.
  @tag evidence: "D-143"
  test "says the CPU and memory the containers ask for, or the defaults, and whether they fit",
       c do
    mock_apply_application_ok()
    mock_apply_deployment_ok()

    computing = fn compute ->
      v2()
      |> Jason.decode!()
      |> Map.merge(%{"schema" => "ehos.manifest/v8", "ehos_yaml" => "ehos.yaml/v7"})
      |> then(&if(compute, do: put_in(&1, ["needs", "compute"], compute), else: &1))
      |> Jason.encode!()
    end

    {:ok, view, _html} = live(c.conn, ~p"/deploy")
    preview(view, c.target, %{image: @image, manifest: computing.(nil)})

    assert view |> element("#deploy-compute") |> render() =~
             "Its containers take the defaults of #{c.target.name}. It fits the quota of"

    {:ok, view, _html} = live(c.conn, ~p"/deploy")

    preview(view, c.target, %{
      image: @image,
      manifest: computing.(%{"cpu" => "250m", "memory" => "512Mi"})
    })

    notice = view |> element("#deploy-compute") |> render()
    assert notice =~ "ask for 250m of CPU and 512Mi of memory"
    assert notice =~ "the most each may use"
    assert notice =~ "It fits the quota of #{c.target.name}"
    assert notice =~ "with room for its rollout"

    {:ok, view, _html} = live(c.conn, ~p"/deploy")
    preview(view, c.target, %{image: @image, manifest: computing.(%{"memory" => "1Gi"})})
    assert view |> element("#deploy-compute") |> render() =~ "It does not fit the quota of"
  end

  # D-175: the review shows the utility services a deployment asks for, and a utility service's
  # own manifest, which offers nothing, is previewed and may be deployed (#1599).
  @tag evidence: "D-175"
  test "shows the utility services asked for, and previews a utility service", c do
    asking =
      v2()
      |> Jason.decode!()
      |> Map.merge(%{"schema" => "ehos.manifest/v9", "ehos_yaml" => "ehos.yaml/v8"})
      |> put_in(["needs", "services"], [%{"name" => "stamps"}, %{"name" => "invoice-pdf"}])
      |> Jason.encode!()

    {:ok, view, _html} = live(c.conn, ~p"/deploy")
    preview(view, c.target, %{image: @image, manifest: asking})

    assert view |> element("#deploy-services") |> render() =~
             "asks to call the utility services stamps, invoice-pdf"

    refute has_element?(view, "#deploy-utility-service")

    name = "invoice-pdf-#{System.unique_integer([:positive])}"

    service =
      Jason.encode!(%{
        "schema" => "ehos.manifest/v9",
        "ehos_yaml" => "ehos.yaml/v8",
        "kind" => "service",
        "application" => name,
        "serves" => [%{"name" => "http", "port" => 8080}],
        "health" => %{"port" => 8081, "ready" => "/ready", "live" => "/live"}
      })

    {:ok, view, _html} = live(c.conn, ~p"/deploy")
    preview(view, c.target, %{image: @image, manifest: service})

    assert has_element?(view, "#deploy-utility-service", "#{name} is a utility service")
    refute has_element?(view, "#deploy-services")
    refute has_element?(view, "#deploy-refusals")
    assert has_element?(view, "#deploy-register-needed", "changes the authority of #{name}")
  end

  # D-140: the review says what the deployment changes of mail against the deployment in force,
  # which the authority digest does not show.
  @tag evidence: "D-140"
  test "says what the deployment widens, narrows, adds and stops of mail", c do
    mock_apply_application_ok()
    mock_apply_deployment_ok()

    asked = %{"level" => "internal", "reply_domains" => ~w(a.example.org)}
    {:ok, _} = Deployments.deploy(c.admin, c.target, @image, mailing(asked))
    now = "in #{c.target.name} now"

    wider = mail_notice(c, %{"level" => "external", "reply_domains" => ~w(b.example.org)})
    assert wider =~ "That is wider than what ledger asks #{now}: mail to people in EHOS's"
    assert wider =~ "It adds replies to b.example.org, which ledger does not ask for #{now}."
    assert wider =~ "It drops replies to a.example.org, which ledger asks for #{now}."

    assert mail_notice(c, asked) =~ "That is the same as what ledger asks #{now}."
    assert mail_notice(c, nil) =~ "asks to send no mail"
  end

  # #2881: while two deployments overlap, the review compares with both: the newest, which starts,
  # may ask for less than the one that still runs.
  @tag evidence: "D-140"
  test "compares mail with an older active deployment while a newer one starts", c do
    mock_apply_application_ok()
    mock_apply_deployment_ok()

    active = %{"level" => "internal", "reply_domains" => ~w(a.example.org)}
    deploy_active!(c, mailing(active))
    {:ok, _} = Deployments.deploy(c.admin, c.target, @image, mailing(nil))

    now = "in #{c.target.name} now"

    counted =
      "EHOS counts together what each deployment of ledger that runs or starts in " <>
        "#{c.target.name} asks."

    assert mail_notice(c, nil) ==
             "This deployment asks to send no mail. Now, ledger asks in #{c.target.name} to " <>
               "send mail through EHOS to people in EHOS's directory only, with replies to " <>
               "a.example.org. #{counted} Once this deployment is active, the workload cannot " <>
               "send mail through EHOS."

    limits = "The mail agreement in #{c.target.name} still limits what the workload sends."

    assert mail_notice(c, active) ==
             "This deployment asks to send mail through EHOS to people in EHOS's directory " <>
               "only, with replies to a.example.org. That is the same as what ledger asks " <>
               "#{now}. #{counted} #{limits}"

    assert mail_notice(c, %{"level" => "external", "reply_domains" => []}) ==
             "This deployment asks to send mail through EHOS to any address. That is wider " <>
               "than what ledger asks #{now}: mail to people in EHOS's directory only. It " <>
               "drops replies to a.example.org, which ledger asks for #{now}. " <>
               "#{counted} #{limits}"
  end

  # #2881: what two deployments ask is compared as one, and neither is said to ask for all of it.
  @tag evidence: "D-140"
  test "compares mail with the widest that two deployments ask together", c do
    mock_apply_application_ok()
    mock_apply_deployment_ok()

    deploy_active!(c, mailing(%{"level" => "external", "reply_domains" => ~w(a.example.org)}))

    newer = %{"level" => "internal", "reply_domains" => ~w(b.example.org)}
    {:ok, _} = Deployments.deploy(c.admin, c.target, @image, mailing(newer))

    assert mail_notice(c, nil) =~
             "Now, ledger asks in #{c.target.name} to send mail through EHOS to any address, " <>
               "with replies to a.example.org, b.example.org."

    assert mail_notice(c, newer) =~
             "That is narrower than what ledger asks in #{c.target.name} now: mail to any " <>
               "address. It drops replies to a.example.org, which ledger asks for in " <>
               "#{c.target.name} now."
  end

  # #2881: the same for reading the people.
  @tag evidence: "D-81"
  test "compares people with an older active deployment while a newer one starts", c do
    mock_apply_application_ok()
    mock_apply_deployment_ok()

    reading = v2() |> with_need("ehos.manifest/v3", "ehos.yaml/v3", "people", "read")
    deploy_active!(c, reading)
    {:ok, _} = Deployments.deploy(c.admin, c.target, @image, v2())

    assert notice(c, "#deploy-people", v2()) ==
             "A deployment of ledger that runs or starts in #{c.target.name} asks to read " <>
               "people of the company, and this one does not. Once this deployment is active, " <>
               "ledger cannot read them."

    # D-259: one that asks in parts for the same list asks for nothing more.
    in_parts =
      with_need(v2(), "ehos.manifest/v11", "ehos.yaml/v9", "people", %{
        "list" => "company"
      })

    for same <- [in_parts, reading] do
      said = notice(c, "#deploy-people", same)

      assert said =~
               "That is not more than ledger asks in #{c.target.name} now. A people agreement " <>
                 "that holds there also covers this deployment, in the parts it gives."

      assert said =~ "the application must name the list in each request"
      refute said =~ "EHOS refuses"
    end

    # The check is asked, and EHOS does not answer it yet.
    checking =
      with_need(v2(), "ehos.manifest/v11", "ehos.yaml/v9", "people", %{
        "list" => "application",
        "capabilities" => "check"
      })

    said = notice(c, "#deploy-people", checking)
    assert said =~ "New in #{c.target.name} with this deployment: the check."
    # An agreement wider than what was asked before stands, and nobody has to agree again.
    assert said =~ "the application must name the list in each request"
    assert said =~ "already covers this, it applies as soon as this deployment is active."
    assert said =~ "For now, EHOS refuses the check, also when a person agreed to it."
  end

  # #2881: the one that starts may be the only one that asks, so the application may have sent
  # and read nothing yet, and the words do not say that it stops.
  @tag evidence: "D-140"
  test "does not say that mail and people stop when only a starting deployment asks", c do
    mock_apply_application_ok()
    mock_apply_deployment_ok()

    asking =
      %{"level" => "internal"}
      |> mailing()
      |> with_need("ehos.manifest/v7", "ehos.yaml/v6", "people", "read")

    deploy_active!(c, mailing(nil))
    {:ok, _} = Deployments.deploy(c.admin, c.target, @image, asking)

    mail = mail_notice(c, nil)
    assert mail =~ "Now, ledger asks in #{c.target.name} to send mail through EHOS to people"
    assert mail =~ "Once this deployment is active, the workload cannot send mail"
    refute mail =~ "stops"

    people = notice(c, "#deploy-people", mailing(nil))
    assert people =~ "A deployment of ledger that runs or starts in #{c.target.name} asks to read"
    refute people =~ "stops"
  end

  defp mailing(mail), do: with_need(v2(), "ehos.manifest/v7", "ehos.yaml/v6", "mail", mail)

  defp with_need(document, schema, ehos_yaml, need, value) do
    document
    |> Jason.decode!()
    |> Map.merge(%{"schema" => schema, "ehos_yaml" => ehos_yaml})
    |> then(&if(value, do: put_in(&1, ["needs", need], value), else: &1))
    |> Jason.encode!()
  end

  defp deploy_active!(c, document) do
    {:ok, %{id: id}} = Deployments.deploy(c.admin, c.target, @image, document)
    Repo.update_all(from(d in Deployment, where: d.id == ^id), set: [state: :active])
  end

  defp mail_notice(c, mail), do: notice(c, "#deploy-mail", mailing(mail))

  # The words of a notice of the preview, each run of white space as one space.
  defp notice(c, selector, document) do
    {:ok, view, _html} = live(c.conn, ~p"/deploy")
    preview(view, c.target, %{image: @image, manifest: document})

    view
    |> element(selector)
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.text()
    |> String.split()
    |> Enum.join(" ")
  end

  # D-41 (#1918): the events a version publishes and subscribes to are authority, so the review
  # names those it adds, removes and changes against the version in force.
  @tag evidence: "D-41"
  test "names the events the deployment adds, removes and changes", c do
    mock_apply_application_ok()
    mock_apply_deployment_ok()

    eventful = fn publishes, subscribes ->
      v2()
      |> Jason.decode!()
      |> Map.put("schema", "ehos.manifest/v10")
      |> put_in(["offers", "publishes"], publishes)
      |> put_in(["needs", "subscribes"], subscribes)
      |> Jason.encode!()
    end

    recorded = fn fields ->
      %{
        "name" => "ledger.entry_recorded.v1",
        "fields" => Enum.map(fields, &%{"name" => &1, "type" => "id"})
      }
    end

    flagged = %{"name" => "ledger.entry_flagged.v1", "fields" => [], "idempotent_on" => []}

    voided = %{
      "name" => "billing.invoice_voided.v1",
      "consumers" => ["ledger.books:inbox:voided"]
    }

    issued = %{
      "name" => "billing.invoice_issued.v1",
      "consumers" => ["ledger.books:inbox:issued"]
    }

    # In force, the entry recorded counts a repeat of its entry_id as one event, and the entry
    # moved counts none.
    moved = %{
      "name" => "ledger.entry_moved.v1",
      "fields" => [%{"name" => "moved_at", "type" => "id"}]
    }

    in_force =
      eventful.(
        [Map.put(recorded.(["entry_id"]), "idempotent_on", ["entry_id"]), flagged, moved],
        [voided]
      )

    {:ok, _} = Deployments.deploy(c.admin, c.target, @image, in_force)

    added = %{
      "name" => "ledger.entry_closed.v1",
      "fields" => [%{"name" => "closed_at", "type" => "timestamp"}],
      "idempotent_on" => ["closed_at"]
    }

    {:ok, view, _html} = live(c.conn, ~p"/deploy")

    preview(view, c.target, %{
      image: @image,
      manifest:
        eventful.(
          [
            recorded.(["entry_id", "amount"]),
            added,
            Map.put(moved, "idempotent_on", ["moved_at"])
          ],
          [issued]
        )
    })

    assert view |> element("#deploy-publications-added") |> render() =~
             ~r/ledger\.entry_closed\.v1.*closed_at: timestamp.*One event for each.*closed_at/s

    assert view |> element("#deploy-publications-removed") |> render() =~
             "ledger.entry_flagged.v1"

    assert view |> element("#deploy-publications-changed") |> render() =~
             ~r/ledger\.entry_recorded\.v1.*adds.*amount: id.*No longer counts a repeat as one event/s

    assert view |> element("#deploy-publications-changed") |> render() =~
             ~r/ledger\.entry_moved\.v1.*One event for each.*moved_at/s

    assert view |> element("#deploy-subscriptions-added") |> render() =~
             "billing.invoice_issued.v1"

    assert view |> element("#deploy-subscriptions-removed") |> render() =~
             "billing.invoice_voided.v1"
  end

  # D-135: hosts outside the installation are authority, so the review names those added and
  # removed against the version in force.
  @tag evidence: "D-135"
  test "names the hosts outside the installation the deployment adds and removes", c do
    mock_apply_application_ok()
    mock_apply_deployment_ok()

    reaching = fn hosts ->
      v2()
      |> Jason.decode!()
      |> Map.merge(%{"schema" => "ehos.manifest/v6", "ehos_yaml" => "ehos.yaml/v5"})
      |> put_in(["needs", "egress"], Enum.map(hosts, &%{"host" => &1}))
      |> Jason.encode!()
    end

    {:ok, _} = Deployments.deploy(c.admin, c.target, @image, reaching.(["old.example.org"]))

    {:ok, view, _html} = live(c.conn, ~p"/deploy")
    preview(view, c.target, %{image: @image, manifest: reaching.(["registry.example.org"])})

    assert view |> element("#deploy-egress-added") |> render() =~ "registry.example.org:443"
    assert view |> element("#deploy-egress-removed") |> render() =~ "old.example.org:443"

    # Step 3 of #883: the needs table shows the host beside the database (#898).
    assert has_element?(
             view,
             "#deploy-need-egress-registry_example_org-443",
             "registry.example.org:443 over TLS"
           )

    # #970: the proxy the operator gives it meets the host.
    assert has_element?(
             view,
             "#deploy-need-egress-registry_example_org-443",
             "its own proxy in #{c.target.name}, once deployed, for a client that uses it"
           )

    assert has_element?(view, "#deploy-need-database", "postgres")
  end

  # #185: another kind of principal may use a capability under the same name.
  test "says a capability whose principals change, as a warning", c do
    mock_apply_application_ok()
    mock_apply_deployment_ok()
    {:ok, _} = Deployments.deploy(c.admin, c.target, @image, v2())

    changed =
      v2()
      |> Jason.decode!()
      |> put_in(["offers", "capabilities", Access.at(0), "principals"], ["agent", "human"])
      |> Jason.encode!()

    {:ok, view, _html} = live(c.conn, ~p"/deploy")
    preview(view, c.target, %{image: @image, manifest: changed})

    changed = ~s(#deploy-grants-changed .redescribed[data-name="ledger.flag_entry"])
    assert has_element?(view, changed <> " .was-principals", ~r/^\s*human\s*$/)
    assert has_element?(view, changed <> " .now-principals", ~r/^\s*agent, human\s*$/)
  end

  test "previews an uploaded manifest", c do
    {:ok, view, _html} = live(c.conn, ~p"/deploy")

    view
    |> form("#deploy-form", deployment: %{environment: c.target.name, image: @image})
    |> render_change()

    manifest =
      file_input(view, "#deploy-upload", :manifest, [
        %{name: "manifest.json", content: v2(), type: "application/json"}
      ])

    render_upload(manifest, "manifest.json")
    view |> form("#deploy-upload") |> render_submit()

    assert has_element?(view, "#deploy-preview", "ledger")
    assert has_element?(view, "#confirm-deploy")
  end

  test "shows every refusal the decision would make, and offers no deploy", c do
    staging = environment_fixture()
    {:ok, view, _html} = live(c.conn, ~p"/deploy")

    preview(view, staging, %{image: @image, manifest: v2()})

    assert has_element?(view, "#deploy-refusals", "#{staging.name} has no resource bound")
    refute has_element?(view, "#confirm-deploy")
  end

  test "refuses an image not named by digest, or no manifest, before any preview", c do
    {:ok, view, _html} = live(c.conn, ~p"/deploy")

    preview(view, c.target, %{image: "ghcr.io/empoweredhouse/ledger:latest", manifest: v2()})
    assert has_element?(view, "#deployment_image-errors", "by its digest")
    refute has_element?(view, "#deploy-refused")
    refute has_element?(view, "#deploy-preview")

    preview(view, c.target, %{image: @image, manifest: "  "})
    assert has_element?(view, "#deployment_manifest-errors", "Paste the manifest")

    # A file uploaded in its place clears what was said under the field, and only that.
    manifest =
      file_input(view, "#deploy-upload", :manifest, [
        %{name: "manifest.json", content: v2(), type: "application/json"}
      ])

    render_upload(manifest, "manifest.json")
    view |> form("#deploy-upload") |> render_submit()
    refute has_element?(view, "#deployment_manifest-errors")

    preview(view, c.target, %{image: @image, manifest: "{}"})
    assert has_element?(view, "#deploy-refused")
    refute has_element?(view, "#deploy-preview")
  end

  test "asks for a new preview when the version in force changed after it", c do
    mock_apply_application_ok()
    mock_apply_deployment_ok()
    {:ok, view, _html} = live(c.conn, ~p"/deploy")
    preview(view, c.target, %{image: @image, manifest: v2()})

    # Someone else deploys it meanwhile.
    {:ok, _} = Deployments.deploy(c.admin, c.target, @image, v2())

    view |> element("#confirm-deploy") |> render_click()

    assert has_element?(view, "#deploy-refused", "changed after the preview")
    refute has_element?(view, "#deploy-preview")
    assert [_one] = Repo.all(Deployment)
  end

  test "shows the preview again when the environment can no longer take it", c do
    mock_apply_application_ok()
    mock_apply_deployment_ok()
    {:ok, view, _html} = live(c.conn, ~p"/deploy")

    with_api =
      v2()
      |> Jason.decode!()
      |> update_in(["serves"], &(&1 ++ [%{"name" => "api", "port" => 4002}]))
      |> Jason.encode!()

    preview(view, c.target, %{image: @image, manifest: with_api})
    assert has_element?(view, "#confirm-deploy")

    # ledger-api's web takes the name ledger's api would have (D-55).
    ledger_api = String.replace(v2(), "\"ledger", "\"ledger-api")
    {:ok, _} = Deployments.deploy(c.admin, c.target, @image, ledger_api)

    view |> element("#confirm-deploy") |> render_click()

    assert has_element?(view, "#deploy-refused", "named as another application's entry")
    assert has_element?(view, "#deploy-refusals", "ledger-api is ledger-api's")
    refute has_element?(view, "#confirm-deploy")
  end

  test "goes to the application's tab with the cluster's refusal said there", c do
    mock_apply_application_ok()
    mock_apply_deployment({:error, {:invalid, "spec.image: no"}})

    {:ok, view, _html} = live(c.conn, ~p"/deploy")
    preview(view, c.target, %{image: @image, manifest: v2()})

    {:ok, tab, _html} =
      view
      |> element("#confirm-deploy")
      |> render_click()
      |> follow_redirect(c.conn, ~p"/applications/ledger/environments/#{c.target.name}")

    assert has_element?(tab, "#flash-error", "did not accept its objects")
    assert [%Deployment{id: id, state: :failed}] = Repo.all(Deployment)
    assert has_element?(tab, "#deployment-#{id}-failure", "spec.image")
  end

  test "says a deployer of one application may not deploy another, and records it", c do
    {:ok, version, :created} = Applications.submit_manifest(c.admin, v2())
    owner = person_fixture()

    bind_role(
      owner,
      "ehos.application_administrator",
      {:application, version.application_id, c.target.id}
    )

    other = String.replace(v2(), "\"ledger", "\"other")
    conn = log_in_person(c.conn, owner)
    {:ok, view, _html} = live(conn, ~p"/deploy")

    preview(view, c.target, %{image: @image, manifest: other})

    assert has_element?(view, "#deploy-refused", "a role that grants ehos.application.deploy")
    assert Repo.get_by(Event, action: "deployment.preview", outcome: :refused)
  end

  test "cancels a preview, and deploys nothing without one", c do
    {:ok, view, _html} = live(c.conn, ~p"/deploy")

    render_click(view, "deploy", %{})
    assert Repo.all(Deployment) == []

    preview(view, c.target, %{image: @image, manifest: v2()})
    view |> element("#cancel-deploy") |> render_click()

    refute has_element?(view, "#deploy-preview")
    assert Repo.all(Deployment) == []
  end

  test "is refused, and recorded, when the deployer lost the capability after the preview", c do
    owner = person_fixture()
    bind_role(owner, "ehos.application_administrator")

    {:ok, view, _html} = live(log_in_person(c.conn, owner), ~p"/deploy")
    preview(view, c.target, %{image: @image, manifest: v2()})
    assert has_element?(view, "#confirm-deploy")

    Repo.delete_all(from b in Ehos.Authority.RoleBinding, where: b.principal_id == ^owner.id)
    view |> element("#confirm-deploy") |> render_click()

    assert has_element?(view, "#deploy-refused", "a role that grants ehos.application.deploy")
    assert Repo.get_by(Event, action: "deployment.deploy", outcome: :refused)
  end

  test "says the environment was removed after the preview", c do
    {:ok, view, _html} = live(c.conn, ~p"/deploy")
    preview(view, c.target, %{image: @image, manifest: v2()})

    Repo.update_all(from(e in Ehos.Environments.Environment, where: e.id == ^c.target.id),
      set: [removed_at: DateTime.utc_now()]
    )

    view |> element("#confirm-deploy") |> render_click()
    assert has_element?(view, "#deploy-refused", "no longer exists")
  end

  test "says why an upload was refused, and previews nothing", c do
    {:ok, view, _html} = live(c.conn, ~p"/deploy")

    view |> form("#deploy-upload") |> render_submit()
    assert has_element?(view, "#deploy-refused", "Choose a manifest")

    large = String.duplicate(" ", Applications.max_manifest_bytes() + 1)

    manifest =
      file_input(view, "#deploy-upload", :manifest, [
        %{name: "manifest.json", content: large, type: "application/json"}
      ])

    assert {:error, [[_ref, :too_large]]} = render_upload(manifest, "manifest.json")
    view |> form("#deploy-upload") |> render_submit()

    assert has_element?(view, "#deploy-refused", "larger than 1 MiB")
    refute has_element?(view, "#deploy-preview")
  end

  test "drops a preview once the form changes, so what is confirmed is what was shown", c do
    {:ok, view, _html} = live(c.conn, ~p"/deploy")
    preview(view, c.target, %{image: @image, manifest: v2()})
    assert has_element?(view, "#confirm-deploy")

    view
    |> form("#deploy-form",
      deployment: %{environment: c.target.name, image: @image <> "b", manifest: v2()}
    )
    |> render_change()

    refute has_element?(view, "#deploy-preview")
    refute has_element?(view, "#confirm-deploy")
  end

  test "drops a preview of a file once another is chosen, and says there is nothing to confirm",
       c do
    {:ok, view, _html} = live(c.conn, ~p"/deploy")

    view
    |> form("#deploy-form", deployment: %{environment: c.target.name, image: @image})
    |> render_change()

    upload = fn name ->
      manifest =
        file_input(view, "#deploy-upload", :manifest, [
          %{name: name, content: v2(), type: "application/json"}
        ])

      render_upload(manifest, name)
      # Choosing a file is a change of the form, as the browser sends it.
      view |> form("#deploy-upload") |> render_change()
    end

    upload.("first.json")
    view |> form("#deploy-upload") |> render_submit()
    assert has_element?(view, "#confirm-deploy")

    upload.("second.json")
    refute has_element?(view, "#deploy-preview")

    render_click(view, "deploy", %{})
    assert has_element?(view, "#deploy-refused", "nothing to confirm")
    assert Repo.all(Deployment) == []
  end

  defp template!(c) do
    {:ok, template} =
      Templates.create(c.admin, %{
        "name" => "sandbox-#{System.unique_integer([:positive])}"
      })

    {:ok, _} =
      Resources.bind_template(c.admin, template, resource_fixture(serves: :non_production))

    template
  end

  # An ephemeral environment of `application`, as its pipeline or a person makes one.
  defp preview_environment!(c, application, template) do
    mock_environment_status_not_found()
    mock_apply_environment_ok()

    {:ok, environment} =
      EnvironmentLifecycle.create_ephemeral(c.admin, %{
        "name" => "#{application}-try-#{System.unique_integer([:positive])}",
        "application" => application,
        "template" => template.name
      })

    environment
  end

  defp mock_apply_deployment(result),
    do: stub(ClusterMock, :apply_deployment, fn _deployment -> result end)
end
