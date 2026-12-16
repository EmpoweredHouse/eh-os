defmodule EhosWeb.DeploymentGraphLiveTest do
  # D-134, #890: from a box in the landscape down into a deployment's domain, drawn by the explorer
  # from the documents that deployment carried, for whoever may see the application there and
  # nobody else.
  # It makes ledger and billing, which other async tests make too (#768).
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
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.Repo

  @moduletag evidence: "D-134"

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

    mock_environment_status_not_found()

    c = %{administrator: administrator, admin: admin, target: target}

    ledger =
      deploy(c, "ledger", [ledger_graph(), ledger_contract_graph("ledger.bookkeeping")], :active)

    billing = deploy(c, "billing", [graph_fixture("billing")], :active)

    Map.merge(c, %{ledger: ledger, billing: billing})
  end

  defp deploy(c, name, documents, state) do
    manifest = @v2 |> File.read!() |> Jason.decode!() |> rename_manifest_v2(name)

    {:ok, deployment} =
      Deployments.deploy(c.admin, c.target, @image, Jason.encode!(manifest), documents: documents)

    Repo.update_all(from(d in Deployment, where: d.id == ^deployment.id), set: [state: state])
    Repo.reload!(deployment)
  end

  defp graph(conn, person, name, deployment, query \\ []),
    do:
      live(
        log_in_person(conn, person),
        ~p"/applications/#{name}/deployments/#{deployment.id}/graph?#{query}"
      )

  defp where(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(".ehg-path [aria-current=location]")
    |> LazyHTML.text()
    |> String.trim()
  end

  defp hrefs(view, selector) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query(selector)
    |> Enum.map(&(&1 |> LazyHTML.attribute("href") |> hd()))
  end

  describe "the landscape" do
    test "opens a box's domain, and a contract in it, on its deployment's page", c do
      {:ok, view, _html} =
        live(
          log_in_person(c.conn, c.administrator),
          ~p"/landscape?#{[environment: c.target.name]}"
        )

      view
      |> element(~s([data-ehg-group$="domain:Ledger.Domain"] button.ehg-group-title))
      |> render_click()

      assert hrefs(view, ".ehg-panel a.ehg-open") == [
               "/applications/ledger/deployments/#{c.ledger.id}/graph?domain=Ledger.Domain"
             ]

      view
      |> element(~s(button[data-ehg-node$="contract:ledger.bookkeeping"]))
      |> render_click()

      assert hrefs(view, ".ehg-panel a.ehg-open") == [
               "/applications/ledger/deployments/#{c.ledger.id}/graph?" <>
                 "domain=Ledger.Domain&at=contract%3Aledger.bookkeeping"
             ]
    end
  end

  describe "a deployment's domain" do
    test "is drawn by the explorer from what the deployment carried", c do
      {:ok, view, _html} = graph(c.conn, c.administrator, "ledger", c.ledger)

      assert has_element?(view, "#graph-explorer-Ledger\\.Domain")
      # D-239: the application's header, and the domain's line leading back to its environment.
      assert has_element?(view, "#object-header h1", "ledger")
      assert has_element?(view, "#object-tab-environments[aria-current=page]")
      assert has_element?(view, "#level-header h2", "The domain ledger")
      assert has_element?(view, ~s(#level-back[href^="/applications/ledger/environments/"]))
      assert has_element?(view, "#graph-how")
      refute has_element?(view, "#graph-later-active")
      refute has_element?(view, "[style]")

      # ledger's domain names two contracts; the deployment carried one's document.
      assert view |> element("#graph-not-carried") |> render() =~ "ledger.chart_of_accounts"
      refute view |> element("#graph-not-carried") |> render() =~ "ledger.bookkeeping"
    end

    # ehos_contract#724: the panel shows what a declaration is for, under its title, where the
    # document says it, and nothing where it does not.
    test "shows a contract's description in the panel where its document has one", c do
      described =
        ledger_graph(fn document ->
          update_in(document, ["nodes", "contract"], fn [bookkeeping | rest] ->
            [Map.put(bookkeeping, "description", "Books each month.\nCloses it once.") | rest]
          end)
        end)

      ledger = deploy(c, "ledger", [described], :active)

      for {deployment, description} <- [
            {ledger, "Books each month.\nCloses it once."},
            {c.ledger, nil}
          ] do
        {:ok, view, _html} = graph(c.conn, c.administrator, "ledger", deployment)
        render_async(view)

        view
        |> element(~s(button[data-ehg-node$="contract:ledger.bookkeeping"]))
        |> render_click()

        assert has_element?(view, ".ehg-panel")

        texts =
          view
          |> render()
          |> LazyHTML.from_fragment()
          |> LazyHTML.query(".ehg-panel .ehg-panel-description")
          |> Enum.map(&LazyHTML.text/1)

        assert texts == List.wrap(description)
      end
    end

    test "starts at a contract it carried, and at the domain for one it did not", c do
      {:ok, view, _html} =
        graph(c.conn, c.administrator, "ledger", c.ledger,
          domain: "Ledger.Domain",
          at: "contract:ledger.bookkeeping"
        )

      # The explorer's path says where it is once the contract's document is drawn.
      render_async(view)
      assert where(view) == "ledger.bookkeeping"
      refute has_element?(view, ".ehg-failed")

      {:ok, view, _html} =
        graph(c.conn, c.administrator, "ledger", c.ledger,
          at: "contract:ledger.chart_of_accounts"
        )

      render_async(view)
      assert where(view) == "ledger"
    end

    test "says a contract's picture could not be loaded where the deployment did not carry it",
         c do
      assert EhosWeb.DeploymentGraphLoader.document(
               {:contract, "ledger.chart_of_accounts"},
               c.ledger.id
             ) ==
               {:error, :not_carried}

      assert {:ok, %{"contract" => "ledger.bookkeeping"}} =
               EhosWeb.DeploymentGraphLoader.document(
                 {:contract, "ledger.bookkeeping"},
                 c.ledger.id
               )

      # Another deployment's document is not this one's.
      assert EhosWeb.DeploymentGraphLoader.document({:domain, "Billing.Domain"}, c.ledger.id) ==
               {:error, :not_carried}

      assert EhosWeb.DeploymentGraphLoader.overlay({:domain, "Ledger.Domain"}, c.ledger.id) ==
               {:ok, nil}
    end

    test "draws under the console's content security policy", c do
      {:ok, view, _html} = graph(c.conn, c.administrator, "ledger", c.ledger)
      render_async(view)

      html = render(view)
      assert html =~ ~s(phx-hook="EhosContractGraph")
      refute has_element?(view, "[style]")
      refute has_element?(view, "style")
      refute has_element?(view, "script")
    end

    test "starts at the domain for a place that is none of its own", c do
      for at <- ["process:ledger.bookkeeping", "contract", "unit:ledger.bookkeeping", "contract:"] do
        {:ok, view, _html} = graph(c.conn, c.administrator, "ledger", c.ledger, at: at)
        render_async(view)
        assert where(view) == "ledger", at
      end
    end

    test "is none for a deployment in an environment that was removed", c do
      Repo.update_all(
        from(e in Ehos.Environments.Environment, where: e.id == ^c.target.id),
        set: [removed_at: DateTime.utc_now(:second)]
      )

      assert {:error, {:redirect, %{to: "/"}}} =
               graph(c.conn, c.administrator, "ledger", c.ledger)
    end

    test "says a later deployment is active, and leads to it", c do
      later = deploy(c, "ledger", [ledger_graph()], :active)

      {:ok, view, _html} = graph(c.conn, c.administrator, "ledger", c.ledger)

      assert hrefs(view, "#graph-later-link") == [
               "/applications/ledger/deployments/#{later.id}/graph"
             ]
    end

    test "says there is nothing to draw for a deployment that carried no domain", c do
      bare = deploy(c, "ledger", [], :active)
      {:ok, view, _html} = graph(c.conn, c.administrator, "ledger", bare)

      assert has_element?(view, "#graph-none")
      refute has_element?(view, "#graph-how")
    end

    test "is linked from the deployment in force on the application's page", c do
      {:ok, view, _html} =
        live(
          log_in_person(c.conn, c.administrator),
          ~p"/applications/ledger/environments/#{c.target.name}"
        )

      assert hrefs(view, "#in-force-graph") == [
               "/applications/ledger/deployments/#{c.ledger.id}/graph"
             ]
    end

    test "is not linked from a deployment in force that carried no graph documents", c do
      deploy(c, "ledger", [], :active)

      {:ok, view, _html} =
        live(
          log_in_person(c.conn, c.administrator),
          ~p"/applications/ledger/environments/#{c.target.name}"
        )

      refute has_element?(view, "#in-force-graph")
    end
  end

  describe "someone who may not see it" do
    test "is sent away as for a deployment that does not exist", c do
      reader = person_fixture()

      bind_role(
        reader,
        "ehos.application_administrator",
        {:application, c.billing.application_id}
      )

      expected =
        {:error,
         {:redirect,
          %{
            to: "/",
            flash: %{
              "error" =>
                "EHOS does not find this deployment, or you cannot see it. Open the application and choose a deployment there."
            }
          }}}

      assert graph(c.conn, reader, "ledger", c.ledger) == expected

      assert graph(c.conn, reader, "ledger", %{id: Ecto.UUID.generate()}) == expected

      # Under another application's name, a deployment is none either.
      assert {:error, {:redirect, %{to: "/"}}} =
               graph(c.conn, c.administrator, "billing", c.ledger)
    end
  end
end
