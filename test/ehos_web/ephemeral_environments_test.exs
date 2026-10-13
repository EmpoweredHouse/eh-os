defmodule EhosWeb.EphemeralEnvironmentsTest do
  # Stage 8, step 1 (#468, D-98, D-100): ephemeral environments through EHOS's API and the console,
  # with the same decisions, records and sentences.
  #
  # Not async: it makes the installation's default template, which is unique across the database
  # (see Ehos.Environments.TemplatesTest).
  use EhosWeb.ConnCase, async: false

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Mox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Credentials
  alias Ehos.Environments
  alias Ehos.Environments.{ClusterMock, Templates}
  alias Ehos.Repo

  @moduletag evidence: "D-98"

  setup :verify_on_exit!

  setup do
    stub(ClusterMock, :environment_status, fn _name -> {:error, :not_found} end)
    stub(ClusterMock, :environment_statuses, fn -> {:ok, %{}} end)
    stub(ClusterMock, :apply_environment, fn _environment -> :ok end)
    stub(ClusterMock, :delete_environment, fn _name -> :ok end)

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")

    {:ok, _} =
      Templates.create(Scope.for_person(administrator), %{"name" => "standard", "default" => true})

    ledger = Repo.insert!(%Application{name: "ledger"})
    deployer = person_fixture()
    bind_role(deployer, "ehos.application_administrator", {:application, ledger.id})

    %{deployer: deployer, ledger: ledger}
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = Credentials.issue(Scope.for_person(person), :ehos)

    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("content-type", "application/json")
  end

  describe "the API" do
    test "makes, extends and removes an ephemeral environment of the deployer's application", c do
      assert %{
               "environment" => %{
                 "name" => "ledger-pr-1",
                 "type" => "ephemeral",
                 "application" => "ledger",
                 "template" => "standard",
                 "expires_at" => expires_at
               }
             } =
               c.conn
               |> as(c.deployer)
               |> post(~p"/api/v1/environments", %{
                 name: "ledger-pr-1",
                 type: "ephemeral",
                 application: "ledger",
                 expires_in: 3600
               })
               |> json_response(201)

      assert %{"environment" => %{"expires_at" => extended}} =
               c.conn
               |> as(c.deployer)
               |> post(~p"/api/v1/environments/ledger-pr-1/extend", %{expires_in: 48 * 3600})
               |> json_response(200)

      assert extended > expires_at

      assert %{
               "error" => "expiry_too_long",
               "message" => "An ephemeral environment lives at most" <> _
             } =
               c.conn
               |> as(c.deployer)
               |> post(~p"/api/v1/environments/ledger-pr-1/extend", %{expires_in: 1_000_000})
               |> json_response(422)

      assert %{"environment" => %{"name" => "ledger-pr-1"}} =
               c.conn
               |> as(c.deployer)
               |> delete(~p"/api/v1/environments/ledger-pr-1", %{confirm: "ledger-pr-1"})
               |> json_response(200)
    end

    test "refuses an ephemeral environment without its application, or of another", c do
      assert %{"error" => "no_application"} =
               c.conn
               |> as(c.deployer)
               |> post(~p"/api/v1/environments", %{name: "x-1", type: "ephemeral"})
               |> json_response(404)

      Repo.insert!(%Application{name: "other"})

      assert %{"error" => "forbidden"} =
               c.conn
               |> as(c.deployer)
               |> post(~p"/api/v1/environments", %{
                 name: "other-1",
                 type: "ephemeral",
                 application: "other"
               })
               |> json_response(403)
    end
  end

  describe "the console" do
    test "a deployer makes one for their application, sees when it expires, and extends it", c do
      {:ok, view, _html} = live(log_in_person(c.conn, c.deployer), ~p"/environments")

      # A deployer may make only an ephemeral environment, of the applications they deploy.
      assert has_element?(view, "#environment_type option[value=ephemeral]")
      refute has_element?(view, "#environment_type option[value=production]")
      assert has_element?(view, "#environment-application option[value=ledger]")
      assert has_element?(view, "#environment-template option[value=standard]")

      view
      |> form("#environment-form",
        environment: %{
          name: "ledger-pr-2",
          type: "ephemeral",
          application: "ledger",
          template: "standard",
          hours: "2"
        }
      )
      |> render_submit()

      environment = Environments.get_environment_by_name("ledger-pr-2")
      assert environment.application_id == c.ledger.id
      assert has_element?(view, "#environments-#{environment.id}-application", "ledger")
      assert has_element?(view, "#environments-#{environment.id}-expires")

      {:ok, page, _html} = live(log_in_person(c.conn, c.deployer), ~p"/environments/ledger-pr-2")
      assert has_element?(page, "#environment-application", "ledger")
      assert has_element?(page, "#environment-template", "standard")

      page |> form("#extend-environment", extend: %{hours: "100"}) |> render_submit()
      assert has_element?(page, "#flash-info", "now expires at")

      assert DateTime.compare(
               Environments.get_environment_by_name("ledger-pr-2").expires_at,
               environment.expires_at
             ) == :gt

      page |> form("#extend-environment", extend: %{hours: "1000"}) |> render_submit()
      assert has_element?(page, "#flash-error", "lives at most 168 hours")
    end

    @tag evidence: "D-100"
    test "a production environment shows no removal to a platform operator", c do
      environment_fixture(%{type: "production", name: "eu"})
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")

      {:ok, view, _html} = live(log_in_person(c.conn, operator), ~p"/environments/eu")
      refute has_element?(view, "#remove-environment")
      refute has_element?(view, "#extend-environment")
    end
  end
end
