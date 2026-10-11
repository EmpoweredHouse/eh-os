defmodule EhosWeb.SignInAgreementLiveTest do
  # D-64, D-70 in the console: the deploy preview says what a deployment adds to sign-in, and an
  # application's tab of an environment lists the pages asking for credentials for it, where its
  # deployers agree and withdraw.
  use EhosWeb.ConnCase, async: true

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Mox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Deployments.ClusterMock
  alias Ehos.Repo
  alias Ehos.SignIn.Agreements

  @moduletag evidence: "D-70"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    production = environment_fixture(%{type: "production"})
    default_binding_fixture(production, resource_fixture(serves: :production))

    ClusterMock
    |> stub(:apply_application, fn _name -> :ok end)
    |> stub(:apply_deployment, fn _spec -> :ok end)

    {:ok, _} = Deployments.deploy(admin, production, @image, manifest("tax", nil))
    tax = Applications.get_application_by_name("tax")

    tax_side = person_fixture()
    bind_role(tax_side, "ehos.application_administrator", {:application, tax.id, production.id})

    %{
      conn: conn,
      admin: admin,
      administrator: administrator,
      production: production,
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
      live(log_in_person(c.conn, person), ~p"/applications/tax?environment=#{c.production.name}")

    view
  end

  describe "the deploy preview" do
    defp preview(c, document) do
      {:ok, view, _html} = live(log_in_person(c.conn, c.administrator), ~p"/deploy")

      view
      |> form("#deploy-form",
        deployment: %{environment: c.production.name, image: @image, manifest: document}
      )
      |> render_submit()

      view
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
      assert has_element?(view, "#deploy-people", "asks to read the company's people")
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

      {:ok, _} = Deployments.deploy(c.admin, c.production, @image, reading)

      view = preview(c, manifest("tax", nil))
      assert has_element?(view, "#deploy-people", "stops reading the company's people")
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
          c.production,
          @image,
          manifest("ledger", %{"applications" => ["tax"]})
        )

      {:ok, _} =
        Agreements.agree(Scope.for_person(c.tax_side), "ledger", c.tax, c.production)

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
        c.production,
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
        c.production,
        @image,
        manifest("ledger", %{"applications" => ["tax"]})
      )

    assert has_element?(view, "#flash-error", "may no longer see tax")
    refute has_element?(view, "#sign-in-requests")
  end

  describe "the application's tab" do
    setup c do
      {:ok, _} =
        Deployments.deploy(
          c.admin,
          c.production,
          @image,
          manifest("ledger", %{"applications" => ["tax"]})
        )

      :ok
    end

    test "lists the pages asking, and its deployer agrees and withdraws", c do
      view = tab(c, c.tax_side)

      assert has_element?(view, "#sign-in-client-ledger", "asks")

      view |> element("#agree-ledger") |> render_click()
      assert has_element?(view, "#flash-info", "ledger's pages may get credentials for tax")
      assert has_element?(view, "#sign-in-client-ledger", "agreed")
      assert has_element?(view, "#sign-in-client-ledger", c.tax_side.email)

      ledger = Applications.get_application_by_name("ledger")
      assert Agreements.agreed(ledger.id, c.production.id) == ["tax"]

      view |> element("#withdraw-ledger") |> render_click()
      assert has_element?(view, "#flash-info", "expires within ten minutes")
      assert Agreements.agreed(ledger.id, c.production.id) == []
      # Still asked, so still listed.
      assert has_element?(view, "#agree-ledger")

      assert ["sign_in.agree", "sign_in.withdraw"] =
               Repo.all(
                 from e in Event,
                   where: e.action in ["sign_in.agree", "sign_in.withdraw"],
                   order_by: e.occurred_at,
                   select: e.action
               )
    end

    test "refuses, and records, an agreement from someone who lost deploy since it opened", c do
      view = tab(c, c.tax_side)
      assert has_element?(view, "#agree-ledger")

      Repo.delete_all(
        from b in Ehos.Authority.RoleBinding, where: b.principal_id == ^c.tax_side.id
      )

      render_click(view, "agree", %{"client" => "ledger"})
      # Refused; and the tab, read again, is no longer theirs.
      assert has_element?(view, "#flash-error", "may no longer see tax")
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
