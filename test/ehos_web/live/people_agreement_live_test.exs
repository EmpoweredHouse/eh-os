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
      view |> element("#agree-#{key(c)}") |> render_click()

      assert has_element?(view, "#reading-#{key(c)}", "agreed")
      assert has_element?(view, "#reading-#{key(c)}", c.administrator.email)
      assert {:ok, [%{agreement: %{}}]} = Agreements.requests(Scope.for_person(c.administrator))

      view |> element("#withdraw-#{key(c)}") |> render_click()
      assert has_element?(view, "#agree-#{key(c)}")
      assert {:ok, [%{agreement: nil}]} = Agreements.requests(Scope.for_person(c.administrator))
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

  test "the application's tab says when its deployment does not ask for everyone", c do
    # One that asks nothing of the people, and one that asks in the parts of ehos.yaml/v9 (D-259).
    in_parts =
      @v2
      |> File.read!()
      |> Jason.decode!()
      |> Map.merge(%{"schema" => "ehos.manifest/v11", "ehos_yaml" => "ehos.yaml/v9"})
      |> put_in(["needs", "people"], %{"list" => "company"})
      |> Jason.encode!()

    {:ok, _} =
      Agreements.agree(Scope.for_person(c.administrator), c.ledger.id, c.target.id)

    for {document, digit} <- [{File.read!(@v2), "b"}, {in_parts, "c"}],
        do: assert_not_in_use(c, document, String.duplicate(digit, 64))
  end

  defp assert_not_in_use(c, document, digest) do
    later = "ghcr.io/empoweredhouse/ledger@sha256:" <> digest

    {:ok, _} =
      Deployments.deploy(Scope.for_person(c.administrator), c.target, later, document)

    # Asked while the first deployment is in force; no longer once only the later one is, as the
    # poller leaves them once the later one is active (Ehos.People.AgreementsTest drives that).
    Ehos.Repo.update_all(
      from(d in Ehos.Deployments.Deployment, where: d.image != ^later),
      set: [state: :superseded]
    )

    tab = ~p"/applications/ledger/environments/#{c.target.name}"
    {:ok, view, _html} = live(log_in_person(c.conn, c.administrator), tab)
    assert has_element?(view, "#people-reading-state", "agreed, not in use")

    assert has_element?(
             view,
             "#people-reading-why",
             "no pending, activating or active deployment here asks with people: read"
           )

    assert has_element?(view, "#people-reading-why", "form of ehos.yaml/v9 for now")
  end
end
