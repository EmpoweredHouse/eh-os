defmodule EhosWeb.UtilityServicePromotionReviewTest do
  # D-175 (#1645): the review of a utility service's promotion, in the console and through EHOS's
  # API, says what an approver confirms for a program with no contract, shows no capability or
  # role, and lists the applications that call the service there with their service agreements;
  # one that adds a host names the callers its approval agrees for.
  # Not async: each test makes ephemeral environments, which take one lock of the installation's.
  use EhosWeb.ConnCase, async: false

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ClusterMocks
  import Ehos.ResourcesFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments.Templates
  alias Ehos.Promotions
  alias Ehos.Repo
  alias Ehos.Services.Agreements

  @moduletag evidence: "D-175"
  @moduletag :capture_log

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/acme/invoice-pdf@sha256:" <> String.duplicate("a", 64)
  @host %{"host" => "api.office.example.org", "port" => 443}

  setup :verify_on_exit!

  setup do
    requester = person_fixture()
    bind_role(requester, "ehos.administrator")
    approver = person_fixture()
    bind_role(approver, "ehos.administrator")

    mock_apply_application_ok()
    mock_environment_status_not_found()
    mock_apply_environment_ok()
    stub(Ehos.Deployments.ClusterMock, :apply_deployment, fn _spec -> :ok end)

    admin = Scope.for_person(requester)

    {:ok, template} =
      Templates.create(admin, %{"name" => "sandbox-#{System.unique_integer([:positive])}"})

    {:ok, _} =
      Ehos.Resources.bind_template(admin, template, resource_fixture(serves: :non_production))

    c = %{
      admin: admin,
      approver: approver,
      template: template,
      production: environment_fixture(%{type: "production"}),
      service: "invoice-pdf-#{System.unique_integer([:positive])}",
      caller: "office-#{System.unique_integer([:positive])}"
    }

    # The service in production, and one application there with a service agreement for it.
    {:ok, _} = promoted(c, c.service, candidate(c, c.service, service_manifest(c.service, [])))
    {:ok, _} = promoted(c, c.caller, candidate(c, c.caller, caller_manifest(c.caller, c.service)))
    service = Applications.get_application_by_name(c.service)
    caller = Applications.get_application_by_name(c.caller)
    {:ok, _} = Agreements.agree(admin, service.id, caller.id, c.production.id)

    c
  end

  test "the console says what the approver confirms and lists the callers there", c do
    promotion = requested(c, [])
    {:ok, view, _html} = review(c, c.service, promotion)

    assert has_element?(view, "#not-verified[data-kind=service]", "is a utility service")
    refute render(view) =~ "specifications"
    refute render(view) =~ "subscribe"
    refute render(view) =~ "Capabilities added"
    assert caller_state(view, c.caller) == "#{c.caller}: agreed"
    refute has_element?(view, "#callers-agreed")
  end

  test "the console says when the service has no deployment in force there for its callers", c do
    # The deployment of the service in production ends, while its caller still asks for it.
    service = Applications.get_application_by_name(c.service)

    Repo.update_all(
      from(d in Deployment,
        where: d.application_id == ^service.id and d.environment_id == ^c.production.id
      ),
      set: [state: :withdrawn]
    )

    promotion = requested(c, [])
    {:ok, view, _html} = review(c, c.service, promotion)

    assert caller_state(view, c.caller) == "#{c.caller}: agreed, service not deployed here"
  end

  test "the console names the callers that an approval agrees for when it adds a host", c do
    promotion = requested(c, [@host])
    {:ok, view, _html} = review(c, c.service, promotion)

    assert has_element?(view, "#callers-agreed", c.caller)
    assert has_element?(view, "#callers-agreed", "api.office.example.org:443")
    assert has_element?(view, "#promotion-egress-added", "api.office.example.org:443")
  end

  test "the review of an application's promotion is the one with a contract", c do
    candidate = candidate(c, c.caller, caller_manifest(c.caller, c.service))
    {:ok, promotion} = Promotions.request(c.admin, c.caller, candidate.id, c.production.name)
    {:ok, view, _html} = review(c, c.caller, promotion)

    assert has_element?(view, "#not-verified", "specifications")
    refute has_element?(view, "#not-verified[data-kind=service]")
    refute has_element?(view, "#service-callers")
    assert render(view) =~ "Capabilities added"
    assert render(view) =~ "Roles that gain capabilities"
  end

  test "the API gives the kind of the application and its callers there", c do
    promotion = requested(c, [])

    assert %{"kind" => "service", "service_callers" => callers} =
             c.approver |> call(~p"/api/v1/promotions/#{promotion.id}") |> json_response(200)

    assert callers == %{
             "named" => [
               %{
                 "application" => c.caller,
                 "asks" => true,
                 "deployed" => true,
                 "agreed" => true,
                 "holds" => true,
                 "application_side" => "not_needed"
               }
             ],
             "others" => nil
           }
  end

  # The text of a caller's line, as one reads it.
  defp caller_state(view, caller) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("#service-caller-#{caller}")
    |> LazyHTML.text()
    |> String.split()
    |> Enum.join(" ")
  end

  defp review(c, name, promotion),
    do:
      build_conn()
      |> log_in_person(c.approver)
      |> live(~p"/applications/#{name}/promotions/#{promotion.id}")

  defp call(person, path) do
    {:ok, %{token: token}} = ehos_credential(person)
    build_conn() |> put_req_header("authorization", "Bearer #{token}") |> get(path)
  end

  # A promotion of the service, naming `egress`, asked for by the administrator.
  defp requested(c, egress) do
    candidate = candidate(c, c.service, service_manifest(c.service, egress))
    {:ok, promotion} = Promotions.request(c.admin, c.service, candidate.id, c.production.name)
    promotion
  end

  defp promoted(c, name, candidate) do
    {:ok, promotion} = Promotions.request(c.admin, name, candidate.id, c.production.name)
    # #1706: an application that asks for a utility service is deployed in production only beside
    # an active deployment of it, so what a promotion deploys is moved to active as the poller would.
    with {:ok, %{deployment: %Deployment{} = deployed}} = approved <-
           Promotions.approve(Scope.for_person(c.approver), promotion.id) do
      activated(deployed)
      approved
    end
  end

  defp service_manifest(name, egress) do
    Jason.encode!(%{
      "schema" => "ehos.manifest/v9",
      "ehos_yaml" => "ehos.yaml/v8",
      "kind" => "service",
      "application" => name,
      "serves" => [%{"name" => "http", "port" => 8080}],
      "health" => %{"port" => 8081, "ready" => "/ready", "live" => "/live"},
      "needs" => if(egress == [], do: %{}, else: %{"egress" => egress})
    })
  end

  defp caller_manifest(name, service) do
    @v2
    |> File.read!()
    |> Jason.decode!()
    |> rename_manifest_v2(name)
    |> Map.merge(%{
      "schema" => "ehos.manifest/v9",
      "ehos_yaml" => "ehos.yaml/v8",
      "needs" => %{"services" => [%{"name" => service}]}
    })
    |> Jason.encode!()
  end

  # A candidate of `name`, running in an ephemeral environment of its own: the one it has, so the
  # test stays within the ephemeral environments one application may have.
  defp candidate(c, name, manifest) do
    _ = Applications.submit_manifest(c.admin, manifest)
    deploy_to = own_ephemeral(name) || created_ephemeral(c, name)
    {:ok, deployment} = Deployments.deploy(c.admin, deploy_to, @image, manifest)
    activated(deployment)
  end

  defp own_ephemeral(name) do
    with %{id: id} <- Applications.get_application_by_name(name) do
      Repo.one(
        from e in Ehos.Environments.Environment,
          where: e.application_id == ^id and is_nil(e.removed_at),
          limit: 1
      )
    end
  end

  defp created_ephemeral(c, name) do
    {:ok, ephemeral} =
      Ehos.EnvironmentLifecycle.create_ephemeral(c.admin, %{
        "name" => "try-#{System.unique_integer([:positive])}",
        "application" => name,
        "template" => c.template.name
      })

    ephemeral
  end

  defp activated(deployment) do
    object = %{
      deployment.object => %{
        "metadata" => %{"name" => deployment.object, "generation" => 1},
        "spec" => deployment.spec,
        "status" => %{
          "deployment" => deployment.id,
          "image" => deployment.image_digest,
          "conditions" => [
            %{"type" => "Available", "status" => "True", "reason" => "Available"},
            %{"type" => "Progressing", "status" => "True", "reason" => "NewReplicaSetAvailable"}
          ]
        }
      }
    }

    _moved = Deployments.reconcile(object, pending_after: 30_000)
    %Deployment{state: :active} = Repo.reload!(deployment)
  end
end
