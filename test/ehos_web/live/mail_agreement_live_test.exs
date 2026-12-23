defmodule EhosWeb.MailAgreementLiveTest do
  # D-140 in the console and EHOS's API: the Installation page lists the applications asking to
  # send mail, where someone who holds ehos.mail.manage agrees, to all asked or to the company's
  # people only, and withdraws; the application's tab of an environment shows the request and its
  # state, and offers no action; the API agrees, changes and withdraws as the page does, and its
  # refusals say what the page says.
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
  alias Ehos.Mail.Agreements
  alias Ehos.Repo

  # An environment's page reads its state from the cluster when it opens.
  setup do: mock_environment_status_not_found()

  @moduletag evidence: "D-140"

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
      |> Map.merge(%{"schema" => "ehos.manifest/v7", "ehos_yaml" => "ehos.yaml/v6"})
      |> put_in(["needs", "mail"], %{
        "level" => "external",
        "reply_domains" => ["reply.office.example.org"]
      })
      |> Jason.encode!()

    {:ok, _} = Deployments.deploy(Scope.for_person(administrator), target, @image, document)

    %{
      conn: conn,
      administrator: administrator,
      admin: Scope.for_person(administrator),
      target: target,
      ledger: Applications.get_application_by_name("ledger")
    }
  end

  defp key(c), do: "#{c.ledger.id}-#{c.target.id}"

  # A later deployment, in force, that asks for mail to any address with `domains`.
  defp ask_mail(c, domains) do
    document =
      @v2
      |> File.read!()
      |> Jason.decode!()
      |> Map.merge(%{"schema" => "ehos.manifest/v7", "ehos_yaml" => "ehos.yaml/v6"})
      |> put_in(["needs", "mail"], %{"level" => "external", "reply_domains" => domains})
      |> Jason.encode!()

    later = "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("b", 64)
    {:ok, _} = Deployments.deploy(c.admin, c.target, later, document)
  end

  defp agreement(c) do
    {:ok, [request]} = Agreements.requests(c.admin)
    request.agreement
  end

  describe "the Installation page" do
    test "someone who holds ehos.mail.manage agrees as asked, to people only, and withdraws", c do
      {:ok, view, _html} =
        live(log_in_person(c.conn, c.administrator), ~p"/installation/mail")

      assert has_element?(view, "#mail-#{key(c)}", "to any address")
      assert has_element?(view, "#mail-#{key(c)}", "No mail agreement")
      assert has_element?(view, "#mail-requests-explained", "These applications ask")

      # The menu offers only what changes the agreement from what it is now.
      assert has_element?(view, "#mail-agree-#{key(c)}", "Agree to request")
      assert has_element?(view, "#mail-agree-internal-#{key(c)}", "Agree to people only")
      refute has_element?(view, "#mail-withdraw-#{key(c)}")

      view |> element("#mail-agree-#{key(c)}") |> render_click()
      assert %{level: :external, reply_domains: ["reply.office.example.org"]} = agreement(c)
      assert has_element?(view, "#mail-#{key(c)}", c.administrator.email)
      refute has_element?(view, "#mail-agree-#{key(c)}")
      assert has_element?(view, "#mail-agree-internal-#{key(c)}", "Narrow to people only")

      view |> element("#mail-agree-internal-#{key(c)}") |> render_click()
      assert %{level: :internal, reply_domains: ["reply.office.example.org"]} = agreement(c)
      refute has_element?(view, "#mail-agree-internal-#{key(c)}")
      assert has_element?(view, "#mail-agree-#{key(c)}", "Widen to any address")

      view |> element("#mail-withdraw-#{key(c)}") |> render_click()
      assert agreement(c) == nil
      assert render(view) =~ "EHOS refuses the next message"

      # A crafted level beyond what is asked is refused by the decision, as the API's is.
      render_hook(view, "mail_agree", %{
        "application" => c.ledger.id,
        "environment" => c.target.id,
        "level" => "everyone"
      })

      assert agreement(c) == nil
    end

    test "agrees as asked when clicked, not as the page was drawn", c do
      {:ok, view, _html} =
        live(log_in_person(c.conn, c.administrator), ~p"/installation/mail")

      # A later deployment, in force too, names another reply domain after the page is drawn.
      document =
        @v2
        |> File.read!()
        |> Jason.decode!()
        |> Map.merge(%{"schema" => "ehos.manifest/v7", "ehos_yaml" => "ehos.yaml/v6"})
        |> put_in(["needs", "mail"], %{
          "level" => "external",
          "reply_domains" => ["reply.office.example.org", "clients.example.org"]
        })
        |> Jason.encode!()

      later = "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("b", 64)
      {:ok, _} = Deployments.deploy(c.admin, c.target, later, document)

      view |> element("#mail-agree-#{key(c)}") |> render_click()

      assert %{reply_domains: ["clients.example.org", "reply.office.example.org"]} = agreement(c)
    end

    # #2779: the menu names what each action does from the agreement and the request together.
    test "offers people only with the request's domains as itself, not as a narrowing", c do
      {:ok, view, _html} =
        live(log_in_person(c.conn, c.administrator), ~p"/installation/mail")

      view |> element("#mail-agree-internal-#{key(c)}") |> render_click()
      assert %{level: :internal, reply_domains: ["reply.office.example.org"]} = agreement(c)

      ask_mail(c, ["reply.office.example.org", "clients.example.org"])
      {:ok, view, _html} = live(log_in_person(c.conn, c.administrator), ~p"/installation/mail")

      assert has_element?(view, "#mail-agree-#{key(c)}", "Widen to any address")

      assert has_element?(
               view,
               "#mail-agree-internal-#{key(c)}",
               "Agree to people only as it is now"
             )
    end

    test "sends someone who lost ehos.mail.manage to the overview, with the refusal", c do
      Ehos.InstallationCluster.mock_list(%{})
      conn = log_in_person(c.conn, c.administrator)
      {:ok, view, _html} = live(conn, ~p"/installation/mail")

      Repo.delete_all(
        from b in Ehos.Authority.RoleBinding, where: b.principal_id == ^c.administrator.id
      )

      bind_role(c.administrator, "ehos.platform_operator")

      {:ok, overview, _html} =
        view
        |> element("#mail-agree-#{key(c)}")
        |> render_click()
        |> follow_redirect(conn, ~p"/installation")

      assert has_element?(overview, "#object-tab-overview[aria-current=page]")
      assert render(overview) =~ "You cannot agree how far an application can send mail."
      assert Repo.all(Ehos.Mail.Agreement) == []

      assert [%{outcome: :refused, reason: "forbidden"}] =
               Repo.all(from e in Event, where: e.action == "mail.agree")
    end

    test "is not shown to someone without ehos.mail.manage, whom Mail sends to the overview", c do
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")
      conn = log_in_person(c.conn, operator)

      {:ok, view, _html} = live(conn, ~p"/installation")
      refute has_element?(view, "#object-tab-mail")
      refute has_element?(view, "#mail-requests")

      assert {:error, {:live_redirect, %{to: "/installation"}}} =
               live(conn, ~p"/installation/mail")

      assert Repo.all(from e in Event, where: e.action == "mail.agree") == []
    end
  end

  test "the application's tab shows the request and its state, and offers no action", c do
    tab = ~p"/applications/ledger/environments/#{c.target.name}"
    {:ok, view, _html} = live(log_in_person(c.conn, c.administrator), tab)

    assert has_element?(view, "#mail-sending-state", "asks, not agreed")
    assert has_element?(view, "#mail-sending-why", "to any address")
    refute has_element?(view, "#mail-sending button")

    {:ok, _} =
      Agreements.agree(c.admin, c.ledger.id, c.target.id, %{level: :internal})

    {:ok, view, _html} = live(log_in_person(c.conn, c.administrator), tab)
    assert has_element?(view, "#mail-sending-state", "agreed: internal")
  end

  describe "EHOS's API" do
    defp call(conn, person, method, path, body \\ nil) do
      {:ok, %{token: token}} = ehos_credential(person)

      conn
      |> put_req_header("authorization", "Bearer #{token}")
      |> put_req_header("content-type", "application/json")
      |> dispatch(@endpoint, method, path, body && Jason.encode!(body))
    end

    test "lists a request, agrees to it, changes it and withdraws it, as the page does", c do
      path = "/api/v1/applications/ledger/environments/#{c.target.name}/mail"

      assert %{
               "requests" => [
                 %{
                   "application" => "ledger",
                   "asks" => %{"level" => "external", "reply_domains" => [_]},
                   "agreed" => nil
                 }
               ]
             } =
               c.conn
               |> call(c.administrator, :get, "/api/v1/mail-agreements")
               |> json_response(200)

      assert %{"agreed" => true, "level" => "internal", "reply_domains" => []} =
               build_conn()
               |> call(c.administrator, :post, path, %{"level" => "internal"})
               |> json_response(200)

      assert %{"level" => "external", "reply_domains" => ["reply.office.example.org"]} =
               build_conn()
               |> call(c.administrator, :post, path, %{
                 "level" => "external",
                 "reply_domains" => ["reply.office.example.org"]
               })
               |> json_response(200)

      assert %{"requests" => [%{"agreed" => %{"level" => "external"}, "by" => by}]} =
               build_conn()
               |> call(c.administrator, :get, "/api/v1/mail-agreements")
               |> json_response(200)

      assert by == c.administrator.email

      assert %{"agreed" => false, "level" => nil, "reply_domains" => []} =
               build_conn() |> call(c.administrator, :delete, path) |> json_response(200)
    end

    test "refuses as the page does, each refusal with its code", c do
      path = "/api/v1/applications/ledger/environments/#{c.target.name}/mail"
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")

      assert %{"error" => "forbidden", "message" => "You cannot agree how far" <> said} =
               c.conn
               |> call(operator, :post, path, %{"level" => "internal"})
               |> json_response(403)

      assert said =~ "ehos.mail.manage"

      assert build_conn()
             |> call(operator, :get, "/api/v1/mail-agreements")
             |> json_response(403) == %{
               "error" => "forbidden",
               "message" =>
                 "You cannot agree how far an application can send mail. Ask a person who manages role bindings for a role that grants ehos.mail.manage."
             }

      for {body, status, code} <- [
            {%{"level" => "everyone"}, 422, "invalid"},
            {%{"level" => "internal", "reply_domains" => "a.example.org"}, 422, "invalid"},
            {%{"level" => "internal", "reply_domains" => ["other.example.org"]}, 409,
             "domain_not_asked"}
          ] do
        assert %{"error" => ^code} =
                 build_conn()
                 |> call(c.administrator, :post, path, body)
                 |> json_response(status)
      end

      assert build_conn() |> call(c.administrator, :delete, path) |> json_response(404) == %{
               "error" => "not_found",
               "message" => "That application, environment or agreement no longer exists."
             }

      assert build_conn()
             |> call(
               c.administrator,
               :post,
               "/api/v1/applications/none/environments/#{c.target.name}/mail",
               %{"level" => "internal"}
             )
             |> json_response(404) == %{
               "error" => "not_found",
               "message" => "That application, environment or agreement no longer exists."
             }
    end
  end
end
