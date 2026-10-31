defmodule EhosWeb.ApplicationLiveTest do
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Repo

  @moduletag evidence: "D-32"

  setup %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator)
    environment = environment_fixture(%{name: "staging"})

    %{
      conn: log_in_person(conn, administrator),
      scope: Scope.for_person(administrator),
      version: version,
      environment: environment,
      application: Applications.get_application_by_name("office")
    }
  end

  defp review(view, version, environment) do
    view
    |> form("#review-#{environment.id}", %{version_id: version.id})
    |> render_submit(%{environment_id: environment.id})
  end

  # D-135: each version lists the hosts outside the installation it lets the workload reach.
  @tag evidence: "D-135"
  test "lists each version's hosts outside the installation, none for a version naming none", %{
    conn: conn,
    scope: scope,
    version: version
  } do
    {:ok, ledger, _} =
      Applications.submit_manifest(
        scope,
        File.read!("test/support/fixtures/manifests/ledger.v2.json")
        |> Jason.decode!()
        |> Map.merge(%{"schema" => "ehos.manifest/v6", "ehos_yaml" => "ehos.yaml/v5"})
        |> put_in(["needs", "egress"], [%{"host" => "registry.example.org"}])
        |> rename_manifest_v2("registry-user")
        |> Jason.encode!()
      )

    {:ok, view, _html} = live(conn, ~p"/applications/registry-user")
    assert has_element?(view, "#versions-#{ledger.id}", "registry.example.org:443")

    {:ok, view, _html} = live(conn, ~p"/applications/office")
    refute has_element?(view, "#versions-#{version.id}", ".example.org")
  end

  test "shows each environment with nothing in force, and the versions", %{
    conn: conn,
    version: version,
    environment: environment
  } do
    {:ok, view, _html} = live(conn, ~p"/applications/office")

    assert has_element?(view, "#environments-#{environment.id}", "none")
    assert has_element?(view, "#versions-#{version.id} [title='#{version.digest}']")

    # #758, #1129: each table says what it is, and that activating deploys nothing.
    assert has_element?(view, "#activation-explained", "through a role binding")

    assert has_element?(
             view,
             "#put-in-force-explained",
             "The image in the environment does not change."
           )

    assert has_element?(view, "#versions-explained", "what changed from the version before it")

    assert has_element?(view, "#versions-#{version.id}", "office.accountant")

    # #177: each role's capabilities by the label the manifest gives whoever binds it, folded
    # under the role's line, which counts them (#710).
    role = ~s(#versions-#{version.id} details.role[data-role="office.accountant"])
    assert has_element?(view, role <> " > summary", "2 capabilities")
    refute has_element?(view, role <> "[open]")
    capability = role <> ~s( [data-capability="office.retrigger_verification"])

    assert has_element?(view, capability, "Ponowienie weryfikacji rejestrowej")
    assert has_element?(view, capability <> ~s( .capability-kind[data-kind="command"]))
  end

  # A tab's content is not rendered while another is open, so what was streamed to it then is gone.
  test "shows the versions again when they are come back to from an environment", %{
    conn: conn,
    version: version,
    environment: environment
  } do
    {:ok, view, _html} =
      live(conn, ~p"/applications/office?#{[environment: environment.name]}")

    refute has_element?(view, "#versions-#{version.id}")

    view |> element("#tab-versions") |> render_click()

    assert has_element?(view, "#versions-#{version.id}")
    assert has_element?(view, "#environments-#{environment.id}")
  end

  test "activating shows what changes first, and then puts the version in force", %{
    conn: conn,
    version: version,
    environment: environment,
    application: application
  } do
    {:ok, view, _html} = live(conn, ~p"/applications/office")

    review(view, version, environment)
    assert has_element?(view, "#activation-review", "office.accountant")
    assert Applications.version_in_force(application, environment) == nil

    view |> element("#confirm-activation") |> render_click()

    assert Applications.version_in_force(application, environment).id == version.id
    assert_patch(view, ~p"/applications/office")
    refute has_element?(view, "#activation-review")

    assert has_element?(
             view,
             "#environments-#{environment.id}",
             String.slice(version.digest, 0, 19)
           )
  end

  # #767: the tab is the application's roles, and an activation is reviewed in its place, at an
  # address of its own that Back and Cancel both leave for the tab, read again.
  test "an activation is reviewed at its own address, in place of the Roles tab", %{
    conn: conn,
    version: version,
    environment: environment
  } do
    {:ok, view, _html} = live(conn, ~p"/applications/office")
    assert has_element?(view, "#tab-versions", "Roles")

    review(view, version, environment)

    assert_patch(
      view,
      ~p"/applications/office?#{[activate: version.id, activate_in: environment.id]}"
    )

    assert has_element?(view, "#activation-review")
    refute has_element?(view, "#versions-tab")

    view |> element("#cancel-activation") |> render_click()
    assert_patch(view, ~p"/applications/office")
    refute has_element?(view, "#activation-review")
    assert has_element?(view, "#versions-#{version.id}")
    assert has_element?(view, "#environments-#{environment.id}")

    # Back from the review's address shows the tab, its lists read again.
    review(view, version, environment)
    render_patch(view, ~p"/applications/office")
    refute has_element?(view, "#activation-review")
    assert has_element?(view, "#versions-#{version.id}")

    # Opened at its address, the review is there at once.
    {:ok, view, _html} =
      live(
        conn,
        ~p"/applications/office?#{[activate: version.id, activate_in: environment.id]}"
      )

    assert has_element?(view, "#activation-review")
  end

  # D-112: a role's grant rule shows beside it, and a version that widens one says so before it is
  # activated.
  @tag evidence: "D-112"
  test "a version whose role may grant another says so on the page and in the review", %{
    conn: conn,
    scope: scope,
    environment: environment
  } do
    ruled =
      manifest_fixture()
      |> update_in(["roles"], fn roles ->
        roles ++
          [
            %{
              "name" => "office.client",
              "label" => "Klient",
              "capabilities" => ["office.open_month"]
            }
          ]
      end)
      |> put_in(["roles", Access.at(0), "may_grant"], ["office.client"])
      |> as_v5()

    version = submit_manifest!(scope.person, ruled)

    {:ok, view, _html} = live(conn, ~p"/applications/office")

    assert has_element?(
             view,
             ~s(#versions-#{version.id} .role[data-role="office.accountant"] .may-grant),
             "office.client"
           )

    refute has_element?(
             view,
             ~s(#versions-#{version.id} .role[data-role="office.client"] .may-grant)
           )

    review(view, version, environment)

    assert has_element?(
             view,
             ~s(#grants-widened .grant-change[data-role="office.accountant"]),
             "office.client"
           )
  end

  # #722: a rule unchanged lets its holders give more when the role it names grows.
  @tag evidence: "D-112"
  test "a version that grows a role others may grant says who may grant it", %{
    conn: conn,
    scope: scope,
    environment: environment
  } do
    ruled = fn client_capabilities ->
      manifest_fixture()
      |> update_in(["roles"], fn roles ->
        roles ++
          [
            %{
              "name" => "office.client",
              "label" => "Klient",
              "capabilities" => client_capabilities
            }
          ]
      end)
      |> put_in(["roles", Access.at(0), "may_grant"], ["office.client"])
      |> as_v5()
    end

    in_force = submit_manifest!(scope.person, ruled.(["office.open_month"]))
    {:ok, _} = Applications.activate(scope, in_force, environment)

    grown =
      submit_manifest!(
        scope.person,
        ruled.(["office.open_month", "office.retrigger_verification"])
      )

    {:ok, view, _html} = live(conn, ~p"/applications/office")
    review(view, grown, environment)

    refute has_element?(view, "#grants-widened")

    assert has_element?(
             view,
             ~s(#grantable-grown .grantable-change[data-role="office.client"]),
             ~r/office\.accountant\s+may grant\s+office\.client,\s+which\s+gains\s+office\.retrigger_verification/
           )
  end

  test "a version that grows a role says who gains what before it is activated", %{
    conn: conn,
    scope: scope,
    environment: environment
  } do
    grown =
      manifest_fixture()
      |> update_in(["roles"], fn roles ->
        roles ++
          [
            %{
              "name" => "office.opener",
              "label" => "Otwierająca",
              "capabilities" => ["office.open_month"]
            }
          ]
      end)

    smaller =
      put_in(manifest_fixture(), ["roles", Access.at(0), "capabilities"], ["office.open_month"])

    narrow = submit_manifest!(scope.person, smaller)
    {:ok, _} = Applications.activate(scope, narrow, environment)
    wide = submit_manifest!(scope.person, grown)

    {:ok, view, _html} = live(conn, ~p"/applications/office")
    review(view, wide, environment)

    # #177: what the role gains is shown as its label and its kind, with the name beside it.
    gained =
      ~s(#roles-grown .role-change[data-role="office.accountant"] ) <>
        ~s([data-capability="office.retrigger_verification"])

    assert has_element?(view, gained, "Ponowienie weryfikacji rejestrowej")
    assert has_element?(view, gained <> ~s( .capability-kind[data-kind="command"]))

    view |> element("#cancel-activation") |> render_click()
    refute has_element?(view, "#activation-review")
  end

  # #177: what a version takes away, and a label changed under the same name, which a diff of
  # names alone would not show.
  test "a version that relabels and takes away says so, by the labels", %{
    conn: conn,
    scope: scope,
    version: version,
    environment: environment
  } do
    {:ok, _} = Applications.activate(scope, version, environment)

    smaller =
      manifest_fixture()
      |> put_in(["capabilities", Access.at(0), "label"], "Otwarcie")
      |> update_in(["capabilities"], &Enum.take(&1, 1))
      |> put_in(["roles", Access.at(0), "capabilities"], ["office.open_month"])

    narrow = submit_manifest!(scope.person, smaller)

    {:ok, view, _html} = live(conn, ~p"/applications/office")
    review(view, narrow, environment)

    removed = ~s(#activation-review [data-capability="office.retrigger_verification"])
    assert has_element?(view, removed, "Ponowienie weryfikacji rejestrowej")

    assert has_element?(
             view,
             ~s(#activation-review .role-change[data-role="office.accountant"]) <>
               ~s( [data-capability="office.retrigger_verification"])
           )

    relabelled = ~s(#activation-review .redescribed[data-name="office.open_month"])
    assert has_element?(view, relabelled <> " .was", "Otwarcie miesiąca księgowego")
    assert has_element?(view, relabelled <> " .now", ~r/^\s*Otwarcie\s*$/)
    refute has_element?(view, "#grants-changed")
    refute has_element?(view, relabelled <> " .principals")
  end

  # #185: another kind of principal may use a capability under the same name: a warning, and the
  # label, which stays, is not said to become itself.
  test "a version that changes who may use a capability says so, as a warning", %{
    conn: conn,
    scope: scope,
    version: version,
    environment: environment
  } do
    {:ok, _} = Applications.activate(scope, version, environment)

    widened =
      put_in(manifest_fixture(), ["capabilities", Access.at(0), "principals"], ["agent", "human"])

    wide = submit_manifest!(scope.person, widened)

    {:ok, view, _html} = live(conn, ~p"/applications/office")
    review(view, wide, environment)

    changed = ~s(#grants-changed .redescribed[data-name="office.open_month"])
    assert has_element?(view, changed <> " .was-principals", ~r/^\s*human\s*$/)
    assert has_element?(view, changed <> " .now-principals", ~r/^\s*agent, human\s*$/)
    refute has_element?(view, changed <> " .was")
  end

  @tag evidence: "D-52"
  test "a version that grants what the one in force grants says it changes no one's authority", %{
    conn: conn,
    scope: scope,
    version: version,
    environment: environment
  } do
    {:ok, _} = Applications.activate(scope, version, environment)

    generated =
      Map.put(manifest_fixture(), "engine", %{"name" => "eh_os_contract", "version" => "1"})

    same = submit_manifest!(scope.person, generated)

    {:ok, view, _html} = live(conn, ~p"/applications/office")
    review(view, same, environment)
    assert has_element?(view, "#authority-unchanged", "changes no one's authority in staging")
    refute has_element?(view, "#roles-grown")

    other = environment_fixture()
    {:ok, view, _html} = live(conn, ~p"/applications/office")
    review(view, same, other)
    refute has_element?(view, "#authority-unchanged")
  end

  test "an activation that another one overtook is refused, and asks for a new review", %{
    conn: conn,
    scope: scope,
    version: version,
    environment: environment,
    application: application
  } do
    {:ok, view, _html} = live(conn, ~p"/applications/office")
    review(view, version, environment)

    relabelled = put_in(manifest_fixture(), ["roles", Access.at(0), "label"], "Accountant")
    other = submit_manifest!(scope.person, relabelled)
    {:ok, _} = Applications.activate(scope, other, environment)

    view |> element("#confirm-activation") |> render_click()

    assert render(view) =~ "changed after the review. Review again."
    assert Applications.version_in_force(application, environment).id == other.id
    refute has_element?(view, "#activation-review")
  end

  # D-135 (#902): only a deployment changes the hosts an application reaches in an environment.
  @tag evidence: "D-135"
  test "a review of a version naming other hosts than the deployment there says to deploy it", %{
    conn: conn,
    scope: scope,
    version: version,
    environment: environment,
    application: application
  } do
    Repo.insert!(%Ehos.Deployments.Deployment{
      application_id: application.id,
      environment_id: environment.id,
      manifest_version_id: version.id,
      image: "ghcr.io/empoweredhouse/office@sha256:" <> String.duplicate("a", 64),
      image_digest: "sha256:" <> String.duplicate("a", 64),
      manifest_digest: version.digest,
      authority_digest: version.authority_digest,
      names: [],
      object: "office-staging",
      deployed_by_id: scope.person.id,
      state: :active,
      spec: %{"egress" => [%{"host" => "registry.example.org", "port" => 443}]}
    })

    {:ok, view, _html} = live(conn, ~p"/applications/office")
    review(view, version, environment)

    assert has_element?(view, "#activation-hosts-not-deployed", "deploy that version instead")
    refute has_element?(view, "#confirm-activation")
  end

  # D-58: an environment removed between the review and the activation.
  test "an activation in an environment removed after the review is refused, and says so", %{
    conn: conn,
    scope: scope,
    version: version,
    environment: environment,
    application: application
  } do
    {:ok, view, _html} = live(conn, ~p"/applications/office")
    review(view, version, environment)

    Mox.stub(Ehos.Environments.ClusterMock, :delete_environment, fn _name -> :ok end)
    {:ok, _removed} = Ehos.Environments.remove(scope, environment, environment.name)

    view |> element("#confirm-activation") |> render_click()

    assert has_element?(view, "#flash-error", "That version or environment does not exist.")
    assert Applications.version_in_force(application, environment) == nil
    refute has_element?(view, "#environments-#{environment.id}")
  end

  test "a review without a version is refused", %{conn: conn, environment: environment} do
    {:ok, view, _html} = live(conn, ~p"/applications/office")

    render_submit(view, "review", %{"environment_id" => environment.id})

    assert render(view) =~ "That version or environment does not exist."
  end

  test "a version or environment that is not the application's is refused", %{
    conn: conn,
    environment: environment
  } do
    {:ok, view, _html} = live(conn, ~p"/applications/office")

    view
    |> form("#review-#{environment.id}")
    |> render_submit(%{version_id: Ecto.UUID.generate(), environment_id: environment.id})

    assert render(view) =~ "That version or environment does not exist."
  end

  # Someone who may review anywhere in the application is told an id names nothing, which is not
  # a refusal of their authority: nothing is recorded, as for a review allowed.
  test "a version or environment that does not exist is not recorded for someone allowed there",
       %{
         conn: conn,
         version: version
       } do
    {:ok, view, _html} = live(conn, ~p"/applications/office")

    render_submit(view, "review", %{
      "version_id" => version.id,
      "environment_id" => Ecto.UUID.generate()
    })

    assert has_element?(view, "#flash-error", "That version or environment does not exist.")
    assert Repo.all(from e in Event, where: e.action == "manifest.review") == []
  end

  @tag evidence: "D-31"
  test "an administrator of another application is sent away", %{application: application} do
    other = person_fixture()
    payroll = Ehos.Repo.insert!(%Applications.Application{name: "payroll4"})
    bind_role(other, "ehos.application_administrator", {:application, payroll.id})

    assert {:error, {:redirect, %{to: "/"}}} =
             build_conn() |> log_in_person(other) |> live(~p"/applications/#{application.name}")

    assert {:ok, _view, _html} =
             build_conn() |> log_in_person(other) |> live(~p"/applications/payroll4")
  end

  test "an application that does not exist is named only to someone who could see it", %{
    conn: conn
  } do
    assert {:error, {:redirect, %{to: "/applications", flash: flash}}} =
             live(conn, ~p"/applications/nothing")

    assert flash["error"] == "No application is named nothing."

    stranger = person_fixture()

    assert {:error, {:redirect, %{to: "/", flash: flash}}} =
             build_conn() |> log_in_person(stranger) |> live(~p"/applications/nothing")

    assert flash["error"] =~ "ehos.application.register"
  end

  # #152: a name no application can have is not found, and not looked up. One holding a NUL is
  # refused before that, as any text PostgreSQL cannot hold (D-49).
  test "a name no application can have is not found", %{conn: conn} do
    for name <- ["OfficeApp", "the_office", String.duplicate("a", 64)] do
      assert {:error, {:redirect, %{to: "/applications", flash: flash}}} =
               live(conn, ~p"/applications/#{name}")

      assert flash["error"] == "No application is named #{name}."
    end

    assert_raise Plug.BadRequestError, fn -> live(conn, ~p"/applications/#{"off\0ice"}") end
  end

  # #767, FM-21: a review asked for by someone who may only deploy is refused and recorded, though
  # they have no Roles tab to open it in.
  @tag evidence: "FM-21"
  test "a review asked for by someone who may only deploy is refused and recorded", %{
    version: version,
    environment: environment
  } do
    deployer = person_fixture()
    bind_role(deployer, "ehos.platform_operator")

    {:ok, view, _html} =
      build_conn() |> log_in_person(deployer) |> live(~p"/applications/office")

    refute has_element?(view, "#tab-versions")

    render_hook(view, "review", %{
      "version_id" => version.id,
      "environment_id" => environment.id
    })

    assert has_element?(view, "#flash-error", "ehos.application.register")
    refute has_element?(view, "#activation-review")

    assert [%Event{outcome: :refused, reason: "forbidden"}] =
             Repo.all(from e in Event, where: e.action == "manifest.review")
  end

  describe "an application administrator bound in one environment" do
    @describetag evidence: "D-31"

    setup %{environment: staging, version: version} do
      production = environment_fixture(%{name: "production"})
      staging_admin = person_fixture()

      bind_role(
        staging_admin,
        "ehos.application_administrator",
        {:application, version.application_id, staging.id}
      )

      %{staging_admin: staging_admin, production: production}
    end

    test "sees that environment only", %{
      staging_admin: staging_admin,
      environment: staging,
      production: production
    } do
      {:ok, view, _html} =
        build_conn() |> log_in_person(staging_admin) |> live(~p"/applications/office")

      assert has_element?(view, "#review-#{staging.id}")
      refute has_element?(view, "#review-#{production.id}")
    end

    # #769: a refused review's address opened directly, rather than from the Roles tab, is
    # refused once: the first render's patch to the page's address is a redirect, so the connected
    # render does not read the refused address again and record it twice (FM-21).
    @tag evidence: "FM-21"
    test "is refused once a review opened at its address in another environment", %{
      staging_admin: staging_admin,
      version: version,
      production: production
    } do
      address = ~p"/applications/office?#{[activate: version.id, activate_in: production.id]}"
      conn = build_conn() |> log_in_person(staging_admin)

      assert {:error, {:live_redirect, %{to: "/applications/office"}}} = live(conn, address)

      assert [%Event{outcome: :refused, reason: "forbidden"}] =
               Repo.all(from e in Event, where: e.action == "manifest.review")
    end

    test "is refused a review of another environment", %{
      staging_admin: staging_admin,
      version: version,
      environment: staging,
      production: production
    } do
      {:ok, view, _html} =
        build_conn() |> log_in_person(staging_admin) |> live(~p"/applications/office")

      html =
        render_submit(view, "review", %{
          "version_id" => version.id,
          "environment_id" => production.id
        })

      refute has_element?(view, "#activation-review")
      assert html =~ "ehos.application.register"
      review(view, version, staging)
      assert has_element?(view, "#activation-review")
    end

    @tag evidence: "FM-21"
    test "is refused a review of another environment, and the refusal is recorded", %{
      staging_admin: staging_admin,
      version: version,
      production: production
    } do
      {:ok, view, _html} =
        build_conn() |> log_in_person(staging_admin) |> live(~p"/applications/office")

      render_submit(view, "review", %{
        "version_id" => version.id,
        "environment_id" => production.id
      })

      assert [%Event{} = row] =
               Repo.all(from e in Event, where: e.action == "manifest.review")

      assert {row.outcome, row.reason, row.capability, row.actor_id} ==
               {:refused, "forbidden", "ehos.application.register", staging_admin.id}

      assert {row.application_id, row.environment_id, row.details} ==
               {version.application_id, production.id, %{"digest" => version.digest}}
    end

    # Authorized before the ids are looked up, as a binding is: someone not allowed there is
    # refused whether or not an id names anything, so the answer does not say which do.
    @tag evidence: "FM-21"
    test "is refused, and recorded, a review naming a version or environment that does not exist",
         %{staging_admin: staging_admin, production: production, version: version} do
      {:ok, view, _html} =
        build_conn() |> log_in_person(staging_admin) |> live(~p"/applications/office")

      unknown = Ecto.UUID.generate()

      attempts = [
        %{"version_id" => unknown, "environment_id" => production.id},
        %{"version_id" => version.id, "environment_id" => unknown},
        %{"version_id" => version.id, "environment_id" => "staging"},
        # A production id in capitals is the same id, and recorded as it.
        %{"version_id" => version.id, "environment_id" => String.upcase(production.id)},
        %{}
      ]

      for params <- attempts do
        render_submit(view, "review", params)
        assert has_element?(view, "#flash-error", "ehos.application.register")
      end

      # A payload that is not even a map names no ids, as an empty one does.
      render_hook(view, "review", ["x"])
      assert has_element?(view, "#flash-error", "ehos.application.register")

      rows = Repo.all(from e in Event, where: e.action == "manifest.review")
      assert length(rows) == 6
      for row <- rows, do: assert({row.outcome, row.reason} == {:refused, "forbidden"})

      recorded = MapSet.new(rows, &{&1.environment_id, &1.details})
      assert MapSet.size(recorded) == 5

      assert recorded ==
               MapSet.new([
                 {production.id, %{"digest" => nil}},
                 {nil, %{"digest" => version.digest, "attempted" => attempted(unknown)}},
                 {nil, %{"digest" => version.digest, "attempted" => attempted("staging")}},
                 {production.id, %{"digest" => version.digest}},
                 {nil, %{"digest" => nil}}
               ])
    end

    test "is refused another application's page", %{staging_admin: staging_admin, conn: conn} do
      _payroll =
        submit_manifest!(administrator_of(conn), rename_manifest(manifest_fixture(), "payroll4"))

      assert {:error, {:redirect, %{to: "/"}}} =
               build_conn() |> log_in_person(staging_admin) |> live(~p"/applications/payroll4")
    end
  end

  defp administrator_of(_conn) do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    administrator
  end

  defp attempted(environment_id), do: %{"environment_id" => inspect(environment_id)}
end
