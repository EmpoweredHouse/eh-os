defmodule EhosWeb.SignInAgreementLiveTest do
  # D-64, D-70 in the console: the deploy preview says what a deployment adds to sign-in, and an
  # application's tab of an environment lists the pages asking for credentials for it, where its
  # deployers agree and withdraw.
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
  alias Ehos.Repo
  alias Ehos.SignIn.Agreements

  # An environment's page reads its state from the cluster when it opens.
  setup do: mock_environment_status_not_found()

  @moduletag evidence: "D-70"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))

    mock_apply_application_ok()

    mock_apply_deployment_ok()

    {:ok, _} = Deployments.deploy(admin, target, @image, manifest("tax", nil))
    tax = Applications.get_application_by_name("tax")

    tax_side = person_fixture()
    bind_role(tax_side, "ehos.application_administrator", {:application, tax.id, target.id})

    %{
      conn: conn,
      admin: admin,
      administrator: administrator,
      target: target,
      tax: tax,
      tax_side: tax_side
    }
  end

  defp manifest(name, sign_in) do
    @v2
    |> File.read!()
    |> Jason.decode!()
    |> rename_manifest_v2(name)
    |> Map.put("ehos_yaml", "ehos.yaml/v2")
    |> then(&if(sign_in, do: Map.put(&1, "sign_in", sign_in), else: &1))
    |> Jason.encode!()
  end

  defp tab(c, person) do
    {:ok, view, _html} =
      live(log_in_person(c.conn, person), ~p"/applications/tax/environments/#{c.target.name}")

    view
  end

  describe "the deploy preview" do
    defp preview(c, document) do
      {:ok, view, _html} = live(log_in_person(c.conn, c.administrator), ~p"/deploy")

      view
      |> form("#deploy-form",
        deployment: %{environment: c.target.name, image: @image, manifest: document}
      )
      |> render_submit()

      view
    end

    # tax's manifest, asking for the people as an ehos.yaml of `schema` does.
    defp asking(schema, manifest_schema, people) do
      "tax"
      |> manifest(nil)
      |> Jason.decode!()
      |> Map.merge(%{"schema" => manifest_schema, "ehos_yaml" => schema})
      |> put_in(["needs", "people"], people)
      |> Jason.encode!()
    end

    @tag evidence: "D-81"
    test "says a deployment asks to read the people, which waits for a people manager", c do
      document =
        "ledger"
        |> manifest(nil)
        |> Jason.decode!()
        |> Map.merge(%{"schema" => "ehos.manifest/v3", "ehos_yaml" => "ehos.yaml/v3"})
        |> put_in(["needs", "people"], "read")
        |> Jason.encode!()

      view = preview(c, document)
      assert has_element?(view, "#deploy-people", "asks to list everyone in the company")
      assert has_element?(view, "#deploy-people", "with this deployment: the list.")
      refute has_element?(view, "#deploy-refusals")

      refute has_element?(preview(c, manifest("ledger", nil)), "#deploy-people")
    end

    @tag evidence: "D-81"
    test "says a deployment stops reading the people the deployment in force reads", c do
      reading =
        "tax"
        |> manifest(nil)
        |> Jason.decode!()
        |> Map.merge(%{"schema" => "ehos.manifest/v3", "ehos_yaml" => "ehos.yaml/v3"})
        |> put_in(["needs", "people"], "read")
        |> Jason.encode!()

      {:ok, _} = Deployments.deploy(c.admin, c.target, @image, reading)

      view = preview(c, manifest("tax", nil))
      assert has_element?(view, "#deploy-people", "does not ask to read the company's people")
    end

    @tag evidence: "D-259"
    test "names both parts a deployment asks, what each adds, and that EHOS refuses them for now",
         c do
      both = %{"list" => "application", "capabilities" => "check"}
      in_parts = asking("ehos.yaml/v9", "ehos.manifest/v11", both)

      view = preview(c, in_parts)

      assert has_element?(
               view,
               "#deploy-people",
               "list only the people with a role in it, and check which of its capabilities"
             )

      assert has_element?(view, "#deploy-people", "the list and the check.")
      assert has_element?(view, "#deploy-people", "It refuses the other requests")

      {:ok, _} =
        Deployments.deploy(
          c.admin,
          c.target,
          @image,
          asking("ehos.yaml/v3", "ehos.manifest/v3", "read")
        )

      # The one in force reads the people, which one that asks in parts does not yet.
      assert has_element?(preview(c, in_parts), "#deploy-people", "stops reading the people")
    end

    @tag evidence: "D-259"
    test "says a deployment starts the reading over one that asks for the same list in parts",
         c do
      in_parts = asking("ehos.yaml/v9", "ehos.manifest/v11", %{"list" => "company"})
      {:ok, _} = Deployments.deploy(c.admin, c.target, @image, in_parts)

      view = preview(c, asking("ehos.yaml/v3", "ehos.manifest/v3", "read"))
      assert has_element?(view, "#deploy-people", "tax reads everyone in the company, if")
    end

    test "says a deployment adds sign-in, and that the application it names waits", c do
      view = preview(c, manifest("ledger", %{"applications" => ["tax"]}))

      assert has_element?(view, "#deploy-sign-in-added")
      assert has_element?(view, "#deploy-sign-in-app-tax", "new")
      assert has_element?(view, "#deploy-sign-in-waits-tax")
      # It waits for the agreement, not the deployment: nothing refuses it (D-70).
      refute has_element?(view, "#deploy-refusals")
    end

    test "says nothing of sign-in for a manifest that declares none", c do
      view = preview(c, manifest("ledger", nil))
      refute has_element?(view, "#deploy-sign-in")
    end

    test "says only what is new against the deployment in force, and what is agreed", c do
      {:ok, _} =
        Deployments.deploy(
          c.admin,
          c.target,
          @image,
          manifest("ledger", %{"applications" => ["tax"]})
        )

      {:ok, _} =
        Agreements.agree(Scope.for_person(c.tax_side), "ledger", c.tax, c.target)

      view = preview(c, manifest("ledger", %{"applications" => ["tax", "pages"]}))

      refute has_element?(view, "#deploy-sign-in-added")
      refute has_element?(view, "#deploy-sign-in-app-tax", "new")
      refute has_element?(view, "#deploy-sign-in-waits-tax")
      assert has_element?(view, "#deploy-sign-in-app-pages", "new")
      assert has_element?(view, "#deploy-sign-in-waits-pages")
    end
  end

  test "the tab lists a request as soon as another application's deployment makes it", c do
    view = tab(c, c.tax_side)
    refute has_element?(view, "#sign-in-requests")

    {:ok, _} =
      Deployments.deploy(
        c.admin,
        c.target,
        @image,
        manifest("ledger", %{"applications" => ["tax"]})
      )

    assert has_element?(view, "#sign-in-client-ledger", "asks")
  end

  # #152: another application's move reads only the sign-in section again, which still finds a
  # binding removed since the tab opened.
  test "another application's move closes a tab no longer theirs", c do
    view = tab(c, c.tax_side)

    Repo.delete_all(from b in Ehos.Authority.RoleBinding, where: b.principal_id == ^c.tax_side.id)

    {:ok, _} =
      Deployments.deploy(
        c.admin,
        c.target,
        @image,
        manifest("ledger", %{"applications" => ["tax"]})
      )

    # D-230: the page goes to the Overview, a LiveView of its own, which says why.
    assert {"/applications/tax", flash} = assert_redirect(view)
    assert flash["error"] =~ "can no longer see tax"
  end

  describe "the application's tab" do
    setup c do
      {:ok, _} =
        Deployments.deploy(
          c.admin,
          c.target,
          @image,
          manifest("ledger", %{"applications" => ["tax"]})
        )

      :ok
    end

    test "lists the pages asking, and its deployer agrees and withdraws", c do
      view = tab(c, c.tax_side)

      assert has_element?(view, "#sign-in-client-ledger", "asks")

      view |> element("#agree-ledger") |> render_click()
      assert has_element?(view, "#flash-info", "The pages of ledger can get credentials for tax")
      assert has_element?(view, "#sign-in-client-ledger", "agreed")
      assert has_element?(view, "#sign-in-client-ledger", c.tax_side.email)

      ledger = Applications.get_application_by_name("ledger")
      assert Agreements.agreed(ledger.id, c.target.id) == ["tax"]

      view |> element("#withdraw-ledger") |> render_click()
      assert has_element?(view, "#flash-info", "expires within 10 minutes")
      assert Agreements.agreed(ledger.id, c.target.id) == []
      # Still asked, so still listed.
      assert has_element?(view, "#agree-ledger")

      assert Repo.all(
               from e in Event,
                 where: e.action in ["sign_in.agree", "sign_in.withdraw"],
                 order_by: e.occurred_at,
                 select: e.action
             ) == ["sign_in.agree", "sign_in.withdraw"]
    end

    test "refuses, and records, an agreement from someone who lost deploy since it opened", c do
      view = tab(c, c.tax_side)
      assert has_element?(view, "#agree-ledger")

      Repo.delete_all(
        from b in Ehos.Authority.RoleBinding, where: b.principal_id == ^c.tax_side.id
      )

      render_click(view, "agree", %{"client" => "ledger"})
      # Refused; and the page, read again, is no longer theirs.
      assert {"/applications/tax", flash} = assert_redirect(view)
      assert flash["error"] =~ "can no longer see tax"
      assert Repo.get_by(Event, action: "sign_in.agree", outcome: :refused, reason: "forbidden")
    end

    test "says when the pages no longer ask, and refuses an agreement to anything else", c do
      view = tab(c, c.tax_side)

      render_click(view, "agree", %{"client" => "nobody"})
      assert has_element?(view, "#flash-error", "no longer ask")

      render_click(view, "agree", %{})
      assert has_element?(view, "#flash-error", "no longer ask")

      assert Repo.aggregate(
               from(e in Event,
                 where: e.action == "sign_in.agree" and e.reason == "not_requested"
               ),
               :count
             ) == 2
    end
  end
end
