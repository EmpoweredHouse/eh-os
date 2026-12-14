defmodule EhosWeb.MyRolesLiveTest do
  use EhosWeb.ConnCase, async: true, group: :ledger_application

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ClusterMocks

  alias Ehos.Accounts.Scope
  alias Ehos.Agents
  alias Ehos.Audit.Event
  alias Ehos.Authority.RoleBinding
  alias Ehos.Repo
  alias EhosWeb.ApplicationLive.Format

  @moduletag evidence: "D-31"

  test "shows a person the roles bound to them, where they hold", %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator, rename_manifest(manifest_fixture(), "office3"))
    staging = environment_fixture(%{name: "staging"})
    grace = person_fixture()

    binding =
      bind_role(grace, "office3.accountant", {:application, version.application_id, staging.id})

    {:ok, view, _html} = conn |> log_in_person(grace) |> live(~p"/account/roles")

    assert has_element?(view, "#my-bindings-#{binding.id}", "office3 in staging")
    # An application's role does not open the application's page, so it is not linked.
    refute has_element?(view, "#my-bindings-#{binding.id} a")
    refute has_element?(view, "#my-bindings-empty")
  end

  test "links a binding to its application when the viewer may open its page", %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator, rename_manifest(manifest_fixture(), "office3"))
    staging = environment_fixture(%{name: "staging"})
    linus = person_fixture()

    binding =
      bind_role(
        linus,
        "ehos.application_administrator",
        {:application, version.application_id, staging.id}
      )

    {:ok, view, _html} = conn |> log_in_person(linus) |> live(~p"/account/roles")

    assert has_element?(view, "#my-bindings-#{binding.id} a[href='/applications/office3']")
  end

  @tag evidence: "D-203"
  test "shows when a data role's role binding in production ends", %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator, rename_manifest(manifest_fixture(), "office3"))
    live = environment_fixture(%{name: "live", type: "production"})
    grace = person_fixture()
    ends = DateTime.add(DateTime.utc_now(:second), 3_600)

    reader =
      Repo.insert!(%RoleBinding{
        principal_id: grace.id,
        role: "ehos.data_reader",
        application_id: version.application_id,
        environment_id: live.id,
        expires_at: ends,
        reason: "Check the invoices of support ticket 4711"
      })

    writer =
      Repo.insert!(%RoleBinding{
        principal_id: grace.id,
        role: "ehos.data_writer",
        application_id: version.application_id,
        environment_id: live.id
      })

    {:ok, view, _html} = conn |> log_in_person(grace) |> live(~p"/account/roles")

    assert has_element?(
             view,
             "#binding-ends-#{reader.id}",
             "Ends #{Format.at(ends)}."
           )

    # The reason is the binder's words about them, shown where role bindings are managed.
    refute has_element?(view, "#binding-ends-#{reader.id} .binding-reason")

    assert has_element?(
             view,
             "#binding-ends-#{writer.id}",
             "It has no end, so it opens no data. A person who manages role bindings here " <>
               "can give it an end."
           )
  end

  # D-131: what an invitation binds, and nothing else.
  test "someone invited and bound nothing more sees ehos.member alone", %{conn: conn} do
    {:ok, view, _html} = conn |> log_in_person(person_fixture()) |> live(~p"/account/roles")

    assert view |> element("#my-bindings") |> render() =~ "ehos.member"
    assert has_element?(view, "#agents-empty #no-agents")
    assert has_element?(view, "#agents-explained", "only the roles of its role")
  end

  test "creates an agent of one's own, and refuses the same name twice", %{conn: conn} do
    grace = person_fixture()
    {:ok, view, _html} = conn |> log_in_person(grace) |> live(~p"/account/roles")

    # The form opens under the head of the card of the agents, and the lists stay.
    view |> element("#new-agent") |> render_click()
    assert has_element?(view, "#agents #agent-form")
    assert has_element?(view, "#my-bindings")

    # Left without creating, the form closes.
    view |> element("#back-to-my-roles") |> render_click()
    assert_patch(view, ~p"/account/roles")
    refute has_element?(view, "#agent-form")

    view |> element("#new-agent") |> render_click()
    view |> form("#agent-form", agent: %{name: "month-closer"}) |> render_submit()

    assert_patch(view, ~p"/account/roles")
    [agent] = Agents.list_agents(Scope.for_person(grace))
    assert agent.owner_id == grace.id
    assert has_element?(view, "#my-agents-#{agent.id}", "month-closer")
    refute has_element?(view, "#agents-empty")

    view |> element("#new-agent") |> render_click()
    html = view |> form("#agent-form", agent: %{name: "month-closer"}) |> render_submit()
    assert html =~ "you have one already"
  end

  @tag evidence: "#344"
  test "says why an agent past the cap is refused", %{conn: conn} do
    grace = person_fixture()
    scope = Scope.for_person(grace)
    for n <- 1..Agents.max_agents(), do: {:ok, _} = Agents.create_agent(scope, "a#{n}")
    {:ok, view, _html} = conn |> log_in_person(grace) |> live(~p"/account/roles?new")

    html = view |> form("#agent-form", agent: %{name: "one more"}) |> render_submit()
    assert html =~ EhosWeb.MyRolesLive.refusal(:too_many_agents)
  end

  # D-39: a crafted event can send anything as the name, or none; it is refused as a name, not as
  # someone signed out.
  @tag evidence: "D-39"
  test "refuses, and records, a name that is not a string", %{conn: conn} do
    grace = person_fixture()
    {:ok, view, _html} = conn |> log_in_person(grace) |> live(~p"/account/roles")

    for params <- [%{"agent" => %{"name" => ["x"]}}, %{"agent" => "x"}, %{}] do
      render_submit(view, "create_agent", params)
      refute has_element?(view, "#flash-error", "Sign in")
    end

    rows = Ehos.Repo.all_by(Ehos.Audit.Event, action: "agent.create", actor_id: grace.id)
    assert length(rows) == 3
    assert Enum.all?(rows, &({&1.outcome, &1.reason} == {:refused, "invalid"}))
  end

  @tag evidence: "D-39"
  test "a crafted name of any length is kept in the record only as far as an id would go",
       %{conn: conn} do
    grace = person_fixture()
    {:ok, view, _html} = conn |> log_in_person(grace) |> live(~p"/account/roles")

    # Far past the 80 code points a name may have, and within what the console's socket accepts.
    render_hook(view, "create_agent", %{"agent" => %{"name" => String.duplicate("n", 100_000)}})

    assert Agents.list_agents(Scope.for_person(grace)) == []

    assert %Event{outcome: :refused, reason: "invalid", details: %{"name" => name}} =
             Repo.one!(from e in Event, where: e.action == "agent.create")

    assert name == String.duplicate("n", 64)
  end

  test "someone signed out is asked to sign in first", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/people/log-in"}}} = live(conn, ~p"/account/roles")
  end

  describe "the applications a person can open" do
    @describetag evidence: "D-82"

    @v2 "test/support/fixtures/manifests/ledger.v2.json"
    @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

    setup do
      mock_apply_application_ok()
      mock_apply_deployment_ok()
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")
      %{admin: Scope.for_person(administrator)}
    end

    defp active(c, sign_in?) do
      environment = environment_fixture()

      Ehos.ResourcesFixtures.default_binding_fixture(
        environment,
        Ehos.ResourcesFixtures.resource_fixture(serves: :non_production)
      )

      manifest =
        @v2
        |> File.read!()
        |> Jason.decode!()
        |> Map.put("ehos_yaml", "ehos.yaml/v2")
        |> then(&if(sign_in?, do: Map.put(&1, "sign_in", %{}), else: &1))
        |> Jason.encode!()

      {:ok, deployment} = Ehos.Deployments.deploy(c.admin, environment, @image, manifest)

      Repo.update_all(from(d in Ehos.Deployments.Deployment, where: d.id == ^deployment.id),
        set: [state: :active, client_key: %{"kty" => "OKP"}]
      )

      {deployment, environment}
    end

    test "links a role to the application's pages where its deployment signs people in", c do
      {signing, with_pages} = active(c, true)
      {_quiet, without_pages} = active(c, false)
      person = person_fixture()
      a = bind_role(person, "ledger.clerk", {:application, signing.application_id, with_pages.id})

      b =
        bind_role(
          person,
          "ledger.clerk",
          {:application, signing.application_id, without_pages.id}
        )

      {:ok, view, _html} = c.conn |> log_in_person(person) |> live(~p"/account/roles")

      address = Ehos.Deployments.web_address("ledger", with_pages.name)
      assert view |> element("#open-#{a.id}") |> render() =~ ~s(href="#{address}")
      refute has_element?(view, "#open-#{b.id}")

      # D-131: someone without the console finds the same pages on their home page.
      Repo.delete_all(
        from b in Ehos.Authority.RoleBinding,
          where: b.principal_id == ^person.id and b.role == "ehos.member"
      )

      home = c.conn |> log_in_person(person, member: false) |> get(~p"/") |> html_response(200)
      links = home |> LazyHTML.from_document() |> LazyHTML.query("#applications a")
      assert LazyHTML.attribute(links, "href") == [address]
      assert LazyHTML.text(links) =~ "ledger in #{with_pages.name}"
    end

    # D-155 (#2029): once the canonical address is withdrawn, the pages are at the domain alone.
    @tag evidence: "D-155"
    test "links the mapped domain once the canonical address of the pages is withdrawn", c do
      {signing, with_pages} = active(c, true)
      person = person_fixture()
      a = bind_role(person, "ledger.clerk", {:application, signing.application_id, with_pages.id})
      web = %{"entry" => "web", "name" => "ledger.client.example"}

      :ok =
        Ehos.Deployments.serve_domains(signing.application_id, with_pages.id, [
          Map.merge(web, %{"switched" => true, "removing" => false, "lost" => false})
        ])

      Repo.update_all(
        from(s in Ehos.Deployments.ServedDomains,
          where:
            s.application_id == ^signing.application_id and s.environment_id == ^with_pages.id
        ),
        set: [
          reported: [
            Map.merge(web, %{"canonical" => "Withdrawn", "certificate" => %{"ready" => "True"}})
          ]
        ]
      )

      {:ok, view, _html} = c.conn |> log_in_person(person) |> live(~p"/account/roles")

      assert view |> element("#open-#{a.id}") |> render() =~
               ~s(href="https://ledger.client.example")
    end

    test "links none of an agent's roles, a platform role, or a deployment not yet a client", c do
      {signing, with_pages} = active(c, true)
      person = person_fixture()
      {:ok, agent} = Agents.create_agent(Scope.for_person(person), "helper")
      scope = {:application, signing.application_id, with_pages.id}
      agents = bind_role(agent, "ledger.clerk", scope)
      platform = bind_role(person, "ehos.application_administrator", scope)

      {:ok, view, _html} = c.conn |> log_in_person(person) |> live(~p"/account/roles")
      refute has_element?(view, "#open-#{agents.id}")
      refute has_element?(view, "#open-#{platform.id}")

      # Active, and signing people in, but with no key reported: no client yet.
      Repo.update_all(from(d in Ehos.Deployments.Deployment, where: d.id == ^signing.id),
        set: [client_key: nil]
      )

      own = bind_role(person, "ledger.clerk", scope)
      {:ok, view, _html} = c.conn |> log_in_person(person) |> live(~p"/account/roles")
      refute has_element?(view, "#open-#{own.id}")
    end
  end
end
