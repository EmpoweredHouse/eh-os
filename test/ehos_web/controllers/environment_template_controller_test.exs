defmodule EhosWeb.EnvironmentTemplateControllerTest do
  # Stage 8, step 1 (#468, D-98): the templates ephemeral environments are made from, through EHOS's
  # API, with the Templates page's checks, records and sentences.
  # Not async: a template's name and the default are unique across the installation, and two tests
  # holding their sandbox transactions open on the same name or both on a default wait on each
  # other's index entries until PostgreSQL finds a deadlock. Decisions themselves are short.
  use EhosWeb.ConnCase, async: false

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Audit.Event
  alias Ehos.Environments.Templates
  alias Ehos.Repo
  alias Ehos.Secrets.Secret

  @moduletag evidence: "D-98"

  setup do
    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")
    %{operator: operator, nobody: person_fixture()}
  end

  defp as(conn, person) do
    {:ok, %{token: token}} = ehos_credential(person)

    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("content-type", "application/json")
  end

  defp refused(action) do
    Repo.all(
      from e in Event,
        where: e.action == ^action and e.outcome == :refused,
        select: %{reason: e.reason, via: e.via, details: e.details}
    )
  end

  test "creates, shows, changes, names a resource for and removes a template", c do
    resource = resource_fixture(name: "trials", serves: :non_production)

    assert %{"template" => created} =
             c.conn
             |> as(c.operator)
             |> post(~p"/api/v1/environment-templates", %{
               "name" => "standard",
               "seed_profile" => "demo",
               "default" => true
             })
             |> json_response(201)

    assert created == %{
             "name" => "standard",
             "seed_profile" => "demo",
             "default" => true,
             "quota" => nil,
             "limits" => nil,
             "bindings" => [],
             "secret_defaults" => %{"applications" => [], "others" => 0}
           }

    assert c.conn
           |> as(c.operator)
           |> post(~p"/api/v1/environment-templates/standard/bindings", %{
             "resource" => resource.name
           })
           |> json_response(201) == %{
             "binding" => %{
               "kind" => "postgres",
               "resource" => "trials",
               "provider" => "cloudnativepg"
             }
           }

    assert %{"template" => %{"seed_profile" => "minimal", "bindings" => [_]}} =
             c.conn
             |> as(c.operator)
             |> patch(~p"/api/v1/environment-templates/standard", %{"seed_profile" => "minimal"})
             |> json_response(200)

    assert c.conn
           |> as(c.operator)
           |> get(~p"/api/v1/environment-templates")
           |> json_response(200) == %{
             "templates" => [
               %{
                 "bindings" => [
                   %{"kind" => "postgres", "resource" => "trials", "provider" => "cloudnativepg"}
                 ],
                 "default" => true,
                 "limits" => nil,
                 "name" => "standard",
                 "quota" => nil,
                 "secret_defaults" => %{"applications" => [], "others" => 0},
                 "seed_profile" => "minimal"
               }
             ]
           }

    assert c.conn
           |> as(c.operator)
           |> delete(~p"/api/v1/environment-templates/standard/bindings/postgres")
           |> json_response(200) == %{"binding" => %{"kind" => "postgres"}}

    assert c.conn
           |> as(c.operator)
           |> delete(~p"/api/v1/environment-templates/standard")
           |> json_response(200) == %{"template" => %{"name" => "standard"}}

    assert Templates.list_templates() == []
  end

  # #988: why a removal is refused as in_use, which the console's template page shows too.
  test "names the applications keeping secret defaults on a template to whoever may list their secrets, and counts the others",
       c do
    {:ok, template} = Templates.create(Scope.for_person(c.operator), %{"name" => "standard"})
    {:ok, _other} = Templates.create(Scope.for_person(c.operator), %{"name" => "other"})
    alpha = Repo.insert!(%Application{name: "alpha988"})
    beta = Repo.insert!(%Application{name: "beta988"})

    for {app, name} <- [{alpha, "smtp_password"}, {alpha, "api_key"}, {beta, "api_key"}] do
      Repo.insert!(%Secret{
        application_id: app.id,
        template_id: template.id,
        name: name,
        path: "templates/standard/#{app.name}/#{name}",
        current_version: 1
      })
    end

    # The platform operator deploys everywhere, so lists every application's.
    assert %{"templates" => [%{"name" => "other"} = other, %{"name" => "standard"} = standard]} =
             c.conn
             |> as(c.operator)
             |> get(~p"/api/v1/environment-templates")
             |> json_response(200)

    assert other["secret_defaults"] == %{"applications" => [], "others" => 0}

    assert standard["secret_defaults"] == %{
             "applications" => [
               %{"name" => "alpha988", "secrets" => 2},
               %{"name" => "beta988", "secrets" => 1}
             ],
             "others" => 0
           }

    # An administrator of one application is named that one, and counts the other.
    administrator = person_fixture()
    bind_role(administrator, "ehos.application_administrator", {:application, alpha.id})

    assert %{"template" => %{"secret_defaults" => kept}} =
             c.conn
             |> as(administrator)
             |> get(~p"/api/v1/environment-templates/standard")
             |> json_response(200)

    assert kept == %{"applications" => [%{"name" => "alpha988", "secrets" => 2}], "others" => 1}

    # Someone who may list neither is told only how many.
    assert c.conn
           |> as(platform_viewer_fixture())
           |> get(~p"/api/v1/environment-templates/standard")
           |> json_response(200) == %{
             "template" => %{
               "bindings" => [],
               "default" => false,
               "limits" => nil,
               "name" => "standard",
               "quota" => nil,
               "secret_defaults" => %{"applications" => [], "others" => 2},
               "seed_profile" => nil
             }
           }
  end

  test "refuses a resource serving production, as the page does", c do
    {:ok, _} = Templates.create(Scope.for_person(c.operator), %{"name" => "standard"})
    production = resource_fixture(serves: :production)

    assert %{"error" => "across_the_line", "message" => message} =
             c.conn
             |> as(c.operator)
             |> post(~p"/api/v1/environment-templates/standard/bindings", %{
               "resource" => production.name
             })
             |> json_response(422)

    assert message == EhosWeb.TemplatesLive.refusal(:across_the_line)
  end

  test "refuses a name no resource has, and a binding that names none", c do
    {:ok, _} = Templates.create(Scope.for_person(c.operator), %{"name" => "standard"})
    conn = as(c.conn, c.operator)

    assert conn
           |> post(~p"/api/v1/environment-templates/standard/bindings", %{
             "resource" => "nothing"
           })
           |> json_response(404) == %{
             "error" => "not_found",
             "message" => "There is no resource of that name."
           }

    assert conn
           |> post(~p"/api/v1/environment-templates/standard/bindings", %{})
           |> json_response(422) == %{"error" => "invalid", "message" => "resource is required."}
  end

  test "a change is refused, and recorded with what was given, before any name is looked up", c do
    for {method, path, action} <- [
          {:patch, "/api/v1/environment-templates/nothing", "environment_template.update"},
          {:delete, "/api/v1/environment-templates/nothing", "environment_template.remove"},
          {:post, "/api/v1/environment-templates/nothing/bindings", "environment_template.bind"},
          {:delete, "/api/v1/environment-templates/nothing/bindings/postgres",
           "environment_template.unbind"}
        ] do
      assert c.conn
             |> as(c.nobody)
             |> dispatch(@endpoint, method, path, %{})
             |> json_response(403) == %{
               "error" => "forbidden",
               "message" =>
                 "You cannot change environment templates. Ask a person who manages role bindings for a role that grants ehos.environment.manage."
             }

      assert [%{reason: "forbidden", via: :api, details: details}] = refused(action)
      assert details["name"] == "nothing" or details["template"] == "nothing"
    end

    assert c.conn
           |> as(c.nobody)
           |> post(~p"/api/v1/environment-templates", %{"name" => "standard"})
           |> json_response(403) == %{
             "error" => "forbidden",
             "message" =>
               "You cannot change environment templates. Ask a person who manages role bindings for a role that grants ehos.environment.manage."
           }
  end

  test "names nothing it cannot find, and refuses reading to someone with no platform capability",
       c do
    assert c.conn
           |> as(c.operator)
           |> get(~p"/api/v1/environment-templates/nothing")
           |> json_response(404) == %{
             "error" => "not_found",
             "message" => "That environment template no longer exists."
           }

    assert c.conn
           |> as(c.operator)
           |> patch(~p"/api/v1/environment-templates/nothing", %{"default" => true})
           |> json_response(404) == %{
             "error" => "not_found",
             "message" => "That environment template no longer exists."
           }

    assert c.conn
           |> as(c.nobody)
           |> get(~p"/api/v1/environment-templates")
           |> json_response(403) == %{
             "error" => "forbidden",
             "message" =>
               "Reading the templates needs one of ehos.application.register, ehos.application.deploy, ehos.release.approve, ehos.environment.manage, ehos.environment.remove_production, ehos.resource.manage."
           }
  end

  test "a missing template and a missing resource of a kind are told apart", c do
    {:ok, _} = Templates.create(Scope.for_person(c.operator), %{"name" => "standard"})

    assert %{"message" => missing_template} =
             c.conn
             |> as(c.operator)
             |> delete(~p"/api/v1/environment-templates/nothing/bindings/postgres")
             |> json_response(404)

    assert missing_template == EhosWeb.TemplatesLive.refusal(:not_found)

    assert %{"message" => missing_binding} =
             c.conn
             |> as(c.operator)
             |> delete(~p"/api/v1/environment-templates/standard/bindings/postgres")
             |> json_response(404)

    assert missing_binding == EhosWeb.TemplatesLive.refusal(:no_binding)
  end

  test "a null default is refused as a field", c do
    assert %{"error" => "invalid", "fields" => %{"default" => [_ | _]}} =
             c.conn
             |> as(c.operator)
             |> post(~p"/api/v1/environment-templates", %{"name" => "a", "default" => nil})
             |> json_response(422)
  end

  test "an invalid name answers with its fields", c do
    assert %{"error" => "invalid", "fields" => %{"name" => [_ | _]}} =
             c.conn
             |> as(c.operator)
             |> post(~p"/api/v1/environment-templates", %{"name" => "Not A Label"})
             |> json_response(422)
  end

  @tag evidence: "D-98"
  test "takes a quota and limits, shows them, gives them back with null, and refuses one above the ceiling",
       c do
    limits = [
      %{
        "type" => "Container",
        "defaultRequest" => %{"cpu" => "100m", "memory" => "128Mi"},
        "default" => %{"memory" => "256Mi"},
        "max" => %{"memory" => "2Gi"}
      }
    ]

    assert %{"template" => %{"quota" => %{"pods" => "10"}, "limits" => ^limits}} =
             c.conn
             |> as(c.operator)
             |> post(~p"/api/v1/environment-templates", %{
               "name" => "large",
               "quota" => %{"pods" => 10},
               "limits" => limits
             })
             |> json_response(201)

    assert %{"template" => %{"quota" => nil, "limits" => ^limits}} =
             c.conn
             |> as(c.operator)
             |> patch(~p"/api/v1/environment-templates/large", %{"quota" => nil})
             |> json_response(200)

    assert %{"error" => "invalid", "fields" => %{"quota" => [why]}} =
             c.conn
             |> as(c.operator)
             |> patch(~p"/api/v1/environment-templates/large", %{"quota" => %{"pods" => "21"}})
             |> json_response(422)

    assert why =~ "pods is more than the ceiling's 20"
  end
end
