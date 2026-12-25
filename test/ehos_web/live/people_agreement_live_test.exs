defmodule EhosWeb.PeopleAgreementLiveTest do
  # D-81 in the console: the people page lists the applications asking to read the people, where a
  # people manager agrees and withdraws; the application's tab of an environment shows the request
  # and its state, and offers no action.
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
  alias Ehos.Deployments
  alias Ehos.People.Agreements

  # An environment's page reads its state from the cluster when it opens.
  setup do: mock_environment_status_not_found()

  @moduletag evidence: "D-81"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))

    mock_apply_application_ok()

    mock_apply_deployment_ok()

    document =
      @v2
      |> File.read!()
      |> Jason.decode!()
      |> Map.merge(%{"schema" => "ehos.manifest/v3", "ehos_yaml" => "ehos.yaml/v3"})
      |> put_in(["needs", "people"], "read")
      |> Jason.encode!()

    {:ok, _} =
      Deployments.deploy(Scope.for_person(administrator), target, @image, document)

    %{
      conn: conn,
      administrator: administrator,
      target: target,
      ledger: Applications.get_application_by_name("ledger")
    }
  end

  defp key(c), do: "#{c.ledger.id}-#{c.target.id}"

  describe "the people page" do
    test "a people manager agrees and withdraws", c do
      {:ok, view, _html} = live(log_in_person(c.conn, c.administrator), ~p"/people")

      assert has_element?(view, "#reading-#{key(c)}", "asks")
      # #760: the section says what it lists.
      assert has_element?(view, "#reading-requests-explained", "These applications ask")
      view |> element("#agree-#{key(c)}-company") |> render_click()

      assert has_element?(view, "#reading-#{key(c)}", "agreed")
      assert has_element?(view, "#reading-#{key(c)}", c.administrator.email)
      assert {:ok, [%{agreement: %{}}]} = Agreements.requests(Scope.for_person(c.administrator))

      view |> element("#withdraw-#{key(c)}") |> render_click()
      assert has_element?(view, "#agree-#{key(c)}-company")
      assert {:ok, [%{agreement: nil}]} = Agreements.requests(Scope.for_person(c.administrator))
    end

    @tag evidence: "D-259"
    test "a people manager agrees to less than asked, and to no more", c do
      {:ok, view, _html} = live(log_in_person(c.conn, c.administrator), ~p"/people")

      assert has_element?(view, "#asked-#{key(c)}", "list everyone in the company")
      # people: read asks for no check, so none is offered.
      refute has_element?(view, "#agree-#{key(c)}-company-check")
      refute has_element?(view, "#agree-#{key(c)}-application-check")

      view |> element("#agree-#{key(c)}-application") |> render_click()

      assert has_element?(view, "#agreed-#{key(c)}", "only the people with a role in it")
      assert has_element?(view, "#flash-info", "list only the people with a role in it.")
      # It asks people: read, whose requests for no list by name are for the company.
      assert has_element?(view, "#flash-info", "only to a request that names it")
      refute has_element?(view, "#flash-info", "EHOS refuses")
      refute has_element?(view, "#agree-#{key(c)}-application")

      # A crafted event is refused by the decision itself.
      render_hook(view, "agree", %{
        "application" => c.ledger.id,
        "environment" => c.target.id,
        "list" => "company",
        "capabilities" => "check"
      })

      assert has_element?(view, "#flash-error", "asks for less")

      assert {:ok, [%{agreement: %{list: :application, checks_capabilities: false}}]} =
               Agreements.requests(Scope.for_person(c.administrator))
    end

    @tag evidence: "D-259"
    test "a people manager agrees to each part an application asks", c do
      deploy_later!(c, in_parts(%{"list" => "application", "capabilities" => "check"}), "d")
      {:ok, view, _html} = live(log_in_person(c.conn, c.administrator), ~p"/people")

      refute has_element?(view, "#agree-#{key(c)}-company")
      assert has_element?(view, "#agree-#{key(c)}-application")
      view |> element("#agree-#{key(c)}-application-check") |> render_click()

      assert has_element?(
               view,
               "#agreed-#{key(c)}",
               "only the people with a role in it, and check which of its capabilities"
             )
    end

    test "is not shown to someone who only reads the people", c do
      reader = person_fixture()
      bind_role(reader, "ehos.people_reader")
      {:ok, view, _html} = live(log_in_person(c.conn, reader), ~p"/people")

      refute has_element?(view, "#reading-requests")

      # A crafted event is refused by the decision itself.
      render_hook(view, "agree", %{"application" => c.ledger.id, "environment" => c.target.id})

      assert {:ok, [%{agreement: nil}]} = Agreements.requests(Scope.for_person(c.administrator))
    end
  end

  test "the application's tab shows the request and its state", c do
    tab = ~p"/applications/ledger/environments/#{c.target.name}"
    {:ok, view, _html} = live(log_in_person(c.conn, c.administrator), tab)

    assert has_element?(view, "#people-reading-state", "asks, not agreed")
    refute has_element?(view, "#people-reading button")

    {:ok, _} =
      Agreements.agree(Scope.for_person(c.administrator), c.ledger.id, c.target.id)

    {:ok, view, _html} = live(log_in_person(c.conn, c.administrator), tab)
    assert has_element?(view, "#people-reading-state", "agreed")
    refute has_element?(view, "#people-reading-state", "not agreed")
  end

  test "the application's tab says when its deployment asks nothing of the people", c do
    {:ok, _} =
      Agreements.agree(Scope.for_person(c.administrator), c.ledger.id, c.target.id)

    deploy_later!(c, File.read!(@v2), "b")

    {:ok, view, _html} = environment_tab(c)
    assert has_element?(view, "#people-reading-state", "agreed, not in use")
    assert has_element?(view, "#people-reading-why", "deployment here asks for them")
  end

  @tag evidence: "D-259"
  test "the application's tab names the parts asked and agreed, and that EHOS refuses the check for now",
       c do
    {:ok, _} =
      Agreements.agree(Scope.for_person(c.administrator), c.ledger.id, c.target.id, %{
        "list" => "application"
      })

    deploy_later!(c, in_parts(%{"list" => "company", "capabilities" => "check"}), "c")

    {:ok, view, _html} = environment_tab(c)

    assert has_element?(
             view,
             "#people-reading-why",
             "asks to list everyone in the company, and check which of its capabilities"
           )

    assert has_element?(view, "#people-reading-why", "EHOS refuses the check")
    assert has_element?(view, "#people-reading-agreed", "only the people with a role in it.")
  end

  defp environment_tab(c) do
    live(
      log_in_person(c.conn, c.administrator),
      ~p"/applications/ledger/environments/#{c.target.name}"
    )
  end

  # The manifest of a file in the form of ehos.yaml/v9 (D-259).
  defp in_parts(people) do
    @v2
    |> File.read!()
    |> Jason.decode!()
    |> Map.merge(%{"schema" => "ehos.manifest/v11", "ehos_yaml" => "ehos.yaml/v9"})
    |> put_in(["needs", "people"], people)
    |> Jason.encode!()
  end

  defp deploy_later!(c, document, digit) do
    later = "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate(digit, 64)

    {:ok, _} =
      Deployments.deploy(Scope.for_person(c.administrator), c.target, later, document)

    # Asked while the first deployment is in force; no longer once only the later one is, as the
    # poller leaves them once the later one is active (Ehos.People.AgreementsTest drives that).
    Ehos.Repo.update_all(
      from(d in Ehos.Deployments.Deployment, where: d.image != ^later),
      set: [state: :superseded]
    )
  end
end
