defmodule EhosWeb.TemplateOriginTest do
  # D-161, rules 5 to 7: a role binding and a people agreement an ephemeral environment got from its
  # environment template say so, wherever they are listed: the role bindings page, a person's own
  # roles, the people page, the application's tab of the environment, and EHOS's API.
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ClusterMocks

  alias Ehos.Accounts.Scope
  alias Ehos.Authority.RoleBinding
  alias Ehos.Environments.{Template, Templates}
  alias Ehos.People.Agreement
  alias Ehos.Repo

  # An environment's page reads its state from the cluster when it opens.
  setup do: mock_environment_status_not_found()

  @moduletag evidence: "D-161"

  setup %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    version = submit_manifest!(administrator)
    environment = environment_fixture()
    {:ok, _in_force} = put_in_force(admin, version, environment)

    {:ok, template} =
      Templates.create(admin, %{"name" => "previews-#{System.unique_integer([:positive])}"})

    ada = person_fixture()

    # As Ehos.TemplateEntries.Given and GivenAgreement write them, set by the administrator.
    binding =
      Repo.insert!(%RoleBinding{
        principal_id: ada.id,
        role: "office.accountant",
        application_id: version.application_id,
        environment_id: environment.id,
        granted_by_id: administrator.id,
        from_template_id: template.id
      })

    Repo.insert!(%Agreement{
      list: :company,
      checks_capabilities: false,
      application_id: version.application_id,
      environment_id: environment.id,
      agreed_by_id: administrator.id,
      from_template_id: template.id
    })

    %{
      conn: conn,
      administrator: administrator,
      ada: ada,
      environment: environment,
      template: template.name,
      binding: binding
    }
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)
    put_req_header(conn, "authorization", "Bearer #{token}")
  end

  test "a person's role bindings and their own roles name the template and who set the entry",
       c do
    said =
      "from the environment template #{c.template}, set by #{c.administrator.email}. " <>
        "It gives no right to grant roles through the application."

    {:ok, view, _html} = live(log_in_person(c.conn, c.administrator), ~p"/bindings/#{c.ada.id}")
    assert has_element?(view, ".from-template[data-template='#{c.template}']", said)

    {:ok, view, _html} = live(log_in_person(c.conn, c.ada), ~p"/account/roles")
    assert has_element?(view, ".from-template[data-template='#{c.template}']", said)
  end

  test "a role binding with no template origin names none", c do
    Repo.update_all(RoleBinding, set: [from_template_id: nil])

    {:ok, view, _html} = live(log_in_person(c.conn, c.administrator), ~p"/bindings/#{c.ada.id}")
    assert has_element?(view, "#bindings-#{c.binding.id}")
    refute has_element?(view, ".from-template")
  end

  test "the people page and the environment's tab name the template and the limit for a pipeline",
       c do
    {:ok, view, _html} = live(log_in_person(c.conn, c.administrator), ~p"/people")

    assert has_element?(
             view,
             "[id^='from-template-']",
             "From the environment template #{c.template}. While a deployment by a pipeline is pending, activating or active there, or one failed after the active deployment"
           )

    {:ok, view, _html} =
      live(
        log_in_person(c.conn, c.administrator),
        ~p"/applications/office/environments/#{c.environment.name}"
      )

    assert has_element?(
             view,
             "#people-reading-from-template",
             "came from the environment template #{c.template}"
           )
  end

  # A later template may take a removed one's name.
  test "a removed environment template is named as removed", c do
    Repo.update_all(Template, set: [removed_at: DateTime.utc_now(:second)])

    {:ok, view, _html} =
      live(log_in_person(c.conn, c.administrator), ~p"/bindings/#{c.ada.id}")

    assert has_element?(
             view,
             ".from-template[data-template='#{c.template} (removed)']",
             "from the environment template #{c.template} (removed)"
           )

    assert [request] =
             c.conn
             |> as(c.administrator)
             |> get(~p"/api/v1/people-agreements")
             |> json_response(200)
             |> Map.fetch!("requests")
             |> Enum.filter(&(&1["environment"] == c.environment.name))

    assert request["from_template"] == "#{c.template} (removed)"
  end

  test "EHOS's API names the template of a role binding and of a people agreement", c do
    bindings =
      c.conn
      |> as(c.administrator)
      |> get(~p"/api/v1/role-bindings")
      |> json_response(200)
      |> Map.fetch!("role_bindings")

    assert [listed] = Enum.filter(bindings, &(&1["id"] == c.binding.id))

    assert Map.take(listed, ["role", "granted_by", "from_template"]) == %{
             "role" => "office.accountant",
             "granted_by" => c.administrator.email,
             "from_template" => c.template
           }

    assert [request] =
             c.conn
             |> as(c.administrator)
             |> get(~p"/api/v1/people-agreements")
             |> json_response(200)
             |> Map.fetch!("requests")
             |> Enum.filter(&(&1["environment"] == c.environment.name))

    assert [mine] =
             c.conn
             |> as(c.ada)
             |> get(~p"/api/v1/me/roles")
             |> json_response(200)
             |> Map.fetch!("roles")
             |> Enum.filter(&(&1["role"] == "office.accountant"))

    assert mine["from_template"] == %{"template" => c.template, "by" => c.administrator.email}

    assert Map.take(request, ["application", "agreed", "by", "from_template"]) == %{
             "application" => "office",
             "agreed" => true,
             "by" => c.administrator.email,
             "from_template" => c.template
           }
  end
end
