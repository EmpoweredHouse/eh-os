defmodule EhosWeb.ApplicationLiveTest do
  use EhosWeb.ConnCase, async: true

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
      application: Applications.get_application_by_name("taxvision")
    }
  end

  defp review(view, version, environment) do
    view
    |> form("#review-#{environment.id}", %{version_id: version.id})
    |> render_submit(%{environment_id: environment.id})
  end

  test "shows each environment with nothing in force, and the versions", %{
    conn: conn,
    version: version,
    environment: environment
  } do
    {:ok, view, _html} = live(conn, ~p"/applications/taxvision")

    assert has_element?(view, "#environments-#{environment.id}", "none")
    assert has_element?(view, "#versions-#{version.id}", version.digest)
    assert has_element?(view, "#versions-#{version.id}", "taxvision.accountant")
  end

  test "activating shows what changes first, and then puts the version in force", %{
    conn: conn,
    version: version,
    environment: environment,
    application: application
  } do
    {:ok, view, _html} = live(conn, ~p"/applications/taxvision")

    review(view, version, environment)
    assert has_element?(view, "#activation-review", "taxvision.accountant")
    assert Applications.version_in_force(application, environment) == nil

    view |> element("#confirm-activation") |> render_click()

    assert Applications.version_in_force(application, environment).id == version.id
    refute has_element?(view, "#activation-review")

    assert has_element?(
             view,
             "#environments-#{environment.id}",
             String.slice(version.digest, 0, 19)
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
              "name" => "taxvision.opener",
              "label" => "Otwierająca",
              "capabilities" => ["taxvision.open_month"]
            }
          ]
      end)

    smaller =
      put_in(manifest_fixture(), ["roles", Access.at(0), "capabilities"], ["taxvision.open_month"])

    narrow = submit_manifest!(scope.person, smaller)
    {:ok, _} = Applications.activate(scope, narrow, environment)
    wide = submit_manifest!(scope.person, grown)

    {:ok, view, _html} = live(conn, ~p"/applications/taxvision")
    review(view, wide, environment)

    assert has_element?(
             view,
             "#roles-grown",
             "taxvision.accountant gains taxvision.retrigger_verification"
           )

    view |> element("#cancel-activation") |> render_click()
    refute has_element?(view, "#activation-review")
  end

  test "an activation that another one overtook is refused, and asks for a new review", %{
    conn: conn,
    scope: scope,
    version: version,
    environment: environment,
    application: application
  } do
    {:ok, view, _html} = live(conn, ~p"/applications/taxvision")
    review(view, version, environment)

    relabelled = put_in(manifest_fixture(), ["roles", Access.at(0), "label"], "Accountant")
    other = submit_manifest!(scope.person, relabelled)
    {:ok, _} = Applications.activate(scope, other, environment)

    view |> element("#confirm-activation") |> render_click()

    assert render(view) =~ "changed after the review. Review again."
    assert Applications.version_in_force(application, environment).id == other.id
    refute has_element?(view, "#activation-review")
  end

  test "a review without a version is refused", %{conn: conn, environment: environment} do
    {:ok, view, _html} = live(conn, ~p"/applications/taxvision")

    render_submit(view, "review", %{"environment_id" => environment.id})

    assert render(view) =~ "That version or environment does not exist."
  end

  test "a version or environment that is not the application's is refused", %{
    conn: conn,
    environment: environment
  } do
    {:ok, view, _html} = live(conn, ~p"/applications/taxvision")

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
    {:ok, view, _html} = live(conn, ~p"/applications/taxvision")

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
    payroll = Ehos.Repo.insert!(%Applications.Application{name: "payroll"})
    bind_role(other, "ehos.application_administrator", {:application, payroll.id})

    assert {:error, {:redirect, %{to: "/"}}} =
             build_conn() |> log_in_person(other) |> live(~p"/applications/#{application.name}")

    assert {:ok, _view, _html} =
             build_conn() |> log_in_person(other) |> live(~p"/applications/payroll")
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

  # A path is decoded without checking UTF-8, so %00 and %FF reach the page as a NUL and as a
  # byte that is not UTF-8, both of which PostgreSQL refuses in a query's parameter.
  @tag evidence: "FM-21"
  test "a name PostgreSQL cannot hold names no application, and a refusal is recorded", %{
    conn: conn
  } do
    stranger = person_fixture()

    for {path, shown, recorded} <- [
          {"/applications/a%00b", ~S("a\0b"), 1},
          {"/applications/a%FFb", ~S("a\xFFb"), 2}
        ] do
      # Shown escaped: the page sends its flash as JSON, which cannot carry the byte %FF is, and
      # as HTML, which drops a NUL.
      assert {:ok, redirected} = conn |> live(path) |> follow_redirect(conn, ~p"/applications")
      assert {:ok, view, _html} = live(redirected)
      assert has_element?(view, "#flash-error", "No application is named #{shown}.")

      assert {:error, {:redirect, %{to: "/"}}} =
               build_conn() |> log_in_person(stranger) |> live(path)

      rows = Repo.all_by(Event, action: "page.open", actor_id: stranger.id)
      assert length(rows) == recorded
      assert Enum.all?(rows, &({&1.outcome, &1.reason} == {:refused, "missing_capability"}))
    end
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
        build_conn() |> log_in_person(staging_admin) |> live(~p"/applications/taxvision")

      assert has_element?(view, "#review-#{staging.id}")
      refute has_element?(view, "#review-#{production.id}")
    end

    test "is refused a review of another environment", %{
      staging_admin: staging_admin,
      version: version,
      environment: staging,
      production: production
    } do
      {:ok, view, _html} =
        build_conn() |> log_in_person(staging_admin) |> live(~p"/applications/taxvision")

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
        build_conn() |> log_in_person(staging_admin) |> live(~p"/applications/taxvision")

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
        build_conn() |> log_in_person(staging_admin) |> live(~p"/applications/taxvision")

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
        submit_manifest!(administrator_of(conn), rename_manifest(manifest_fixture(), "payroll"))

      assert {:error, {:redirect, %{to: "/"}}} =
               build_conn() |> log_in_person(staging_admin) |> live(~p"/applications/payroll")
    end
  end

  defp administrator_of(_conn) do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    administrator
  end

  defp attempted(environment_id), do: %{"environment_id" => inspect(environment_id)}
end
