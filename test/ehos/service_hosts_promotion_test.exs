defmodule Ehos.ServiceHostsPromotionTest do
  # D-175 (#1619): a promotion of a utility service that adds a host, or a port of a host, measured
  # against its version in force there, is a decision of its callers too. The request keeps the
  # added hosts and each application with a service agreement there; the approval reads them again
  # under the environment's lock and needs ehos.release.approve there for each, beside what the
  # service's own promotion needs; it is refused, and the promotion stays requested, when the
  # approver lacks one or a caller came after the request; one that passes is each caller's side's
  # agreement to the added hosts, so none is cut off. A dropped host needs nothing of the kind.
  # Not async: each test makes several ephemeral environments, which take one lock of the
  # installation's, and beside the async modules that do too the wait passes the statement's
  # timeout.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ClusterMocks
  import Ehos.ResourcesFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Deployments.{Deployment, Promotion}
  alias Ehos.Environments.Templates
  alias Ehos.Promotions
  alias Ehos.Services.Agreements

  @moduletag evidence: "D-175"
  @moduletag :capture_log

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/acme/invoice-pdf@sha256:" <> String.duplicate("a", 64)
  @first %{"host" => "api.office.example.org", "port" => 443}
  @second %{"host" => "files.office.example.org", "port" => 443}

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
      approver: Scope.for_person(approver),
      template: template,
      production: environment_fixture(%{type: "production"}),
      service: "invoice-pdf-#{System.unique_integer([:positive])}",
      caller: "office-#{System.unique_integer([:positive])}"
    }

    # The service in production, naming no host, and one application that calls it there.
    {:ok, _} = promoted(c, c.service, candidate(c, c.service, service_manifest(c.service, [])))
    {:ok, _} = promoted(c, c.caller, candidate(c, c.caller, caller_manifest(c.caller, c.service)))
    service = Applications.get_application_by_name(c.service)
    caller = Applications.get_application_by_name(c.caller)
    {:ok, _} = Agreements.agree(admin, service.id, caller.id, c.production.id)

    # Who may approve the service's promotions and register its authority there, and no more.
    owner = person_fixture()
    bind_role(owner, "ehos.process_owner", {:application, service.id})
    bind_role(owner, "ehos.registrar", {:application, service.id})

    Map.merge(c, %{service_app: service, caller_app: caller, owner: Scope.for_person(owner)})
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

  # A candidate of `name`, running in an ephemeral environment of its own: the one it has, so a
  # test that promotes several versions stays within the ephemeral environments one application
  # may have. A candidate deployed before there is superseded, its promotion decided already.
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

  defp promoted(c, name, candidate) do
    {:ok, promotion} = Promotions.request(c.admin, name, candidate.id, c.production.name)
    # #1706: an application that asks for a utility service is deployed in production only beside
    # an active deployment of it, so what a promotion deploys is moved to active as the poller would.
    with {:ok, %{deployment: %Deployment{} = deployed}} = approved <-
           Promotions.approve(c.approver, promotion.id) do
      activated(deployed)
      approved
    end
  end

  # A promotion of the service, naming `egress`, asked for by the administrator.
  defp requested(c, egress) do
    candidate = candidate(c, c.service, service_manifest(c.service, egress))
    {:ok, promotion} = Promotions.request(c.admin, c.service, candidate.id, c.production.name)
    {candidate, promotion}
  end

  defp holds?(c, caller),
    do:
      Enum.any?(
        Agreements.holding(),
        &(&1.environment_id == c.production.id and &1.application_id == caller.id)
      )

  defp approvals(promotion_id) do
    Repo.all(
      from e in Event,
        where:
          e.action == "promotion.approve" and
            e.details["promotion_id"] == ^promotion_id,
        order_by: e.occurred_at,
        select: {e.outcome, e.reason, e.details}
    )
  end

  # A second application in production that calls the service, with a service agreement whose
  # application's side is given.
  defp second_caller(c) do
    name = "ledger-#{System.unique_integer([:positive])}"
    {:ok, _} = promoted(c, name, candidate(c, name, caller_manifest(name, c.service)))
    caller = Applications.get_application_by_name(name)
    {:ok, _} = Agreements.agree(c.admin, c.service_app.id, caller.id, c.production.id)
    caller
  end

  test "a request keeps the hosts it adds and the callers there, holding or not", c do
    {_candidate, promotion} = requested(c, [@first])

    assert promotion.adds_hosts == ["api.office.example.org:443"]
    assert promotion.callers == [c.caller_app.id]
  end

  test "the first host with callers in place cuts none off once approved", c do
    assert holds?(c, c.caller_app)
    {_candidate, promotion} = requested(c, [@first])

    assert {:ok, %Promotion{state: :approved}} = Promotions.approve(c.approver, promotion.id)

    # The approval agreed for the caller's side: it holds against the service's new hosts.
    assert holds?(c, c.caller_app)

    {:ok, requests} =
      Agreements.requests(c.admin, c.service_app, c.production)

    assert [%{application_side: :agreed, hosts: ["api.office.example.org:443"]}] = requests

    assert [{:allowed, nil, %{"callers" => callers}}] = approvals(promotion.id)
    assert callers["adds"] == ["api.office.example.org:443"]
    assert callers["agreed"] == [c.caller_app.id]
  end

  test "is refused, and stays requested, when the approver may not approve for a caller", c do
    {_candidate, promotion} = requested(c, [@first])

    assert Promotions.approve(c.owner, promotion.id) == {:error, :callers_not_held}
    assert %Promotion{state: :requested} = Repo.reload!(promotion)
    assert holds?(c, c.caller_app)

    # The caller is named to the approver, who may not open it, as D-132 names a reader.
    assert {:ok, %{callers: %{named: ["an application you may not open"], held: false}}} =
             Promotions.review(c.owner, promotion.id)

    assert [{:refused, "callers_not_held", %{"callers" => recorded}}] = approvals(promotion.id)
    assert recorded["applications"] == []
    assert recorded["hidden"] == true
  end

  test "passes when the approver holds ehos.release.approve for each caller there", c do
    {_candidate, promotion} = requested(c, [@first])
    bind_role(c.owner.person, "ehos.process_owner", {:application, c.caller_app.id})

    assert {:ok, %Promotion{state: :approved}} = Promotions.approve(c.owner, promotion.id)
    assert holds?(c, c.caller_app)
  end

  test "is refused when an application was given a service agreement after the request", c do
    {candidate, promotion} = requested(c, [@first])
    later = second_caller(c)

    assert Promotions.approve(c.approver, promotion.id) == {:error, :callers_changed}
    assert %Promotion{state: :requested} = Repo.reload!(promotion)

    assert {:ok, %{callers: %{changed: true}, approvable?: false}} =
             Promotions.review(c.approver, promotion.id)

    # Asked again by the same person for the same candidate, it keeps both callers, and passes.
    {:ok, again} = Promotions.request(c.admin, c.service, candidate.id, c.production.name)
    assert again.id != promotion.id
    assert again.callers == Enum.sort([c.caller_app.id, later.id])
    assert {:ok, %Promotion{state: :approved}} = Promotions.approve(c.approver, again.id)
    assert holds?(c, c.caller_app) and holds?(c, later)
  end

  test "a host replaced by another is agreed to as the promoted version names them", c do
    {_candidate, first} = requested(c, [@first])
    {:ok, _} = Promotions.approve(c.approver, first.id)

    {_candidate, promotion} = requested(c, [@second])
    assert promotion.adds_hosts == ["files.office.example.org:443"]
    {:ok, _} = Promotions.approve(c.approver, promotion.id)

    agreement =
      Repo.get_by!(Ehos.Services.Agreement,
        service_id: c.service_app.id,
        application_id: c.caller_app.id,
        environment_id: c.production.id
      )

    assert agreement.application_hosts == ["files.office.example.org:443"]
    assert holds?(c, c.caller_app)
  end

  test "a port of a host added is a host added", c do
    {_candidate, first} = requested(c, [@first])
    {:ok, _} = Promotions.approve(c.approver, first.id)

    {_candidate, promotion} = requested(c, [@first, %{@first | "port" => 8443}])
    assert promotion.adds_hosts == ["api.office.example.org:8443"]
    assert Promotions.approve(c.owner, promotion.id) == {:error, :callers_not_held}
  end

  test "one that drops a host needs only the service's own approval", c do
    {_candidate, first} = requested(c, [@first, @second])
    {:ok, _} = Promotions.approve(c.approver, first.id)

    {_candidate, promotion} = requested(c, [@first])
    assert promotion.adds_hosts == [] and promotion.callers == []

    assert {:ok, %Promotion{state: :approved}} = Promotions.approve(c.owner, promotion.id)
    assert holds?(c, c.caller_app)
  end

  test "agrees to the added hosts only: a caller whose side waits for the hosts before waits",
       c do
    {_candidate, first} = requested(c, [@first])
    {:ok, _} = Promotions.approve(c.approver, first.id)
    later = second_caller(c)
    refute holds?(c, later)

    {_candidate, promotion} = requested(c, [@first, @second])
    assert {:ok, %Promotion{state: :approved}} = Promotions.approve(c.approver, promotion.id)

    refute holds?(c, later)
    assert holds?(c, c.caller_app)
  end

  test "a side kept from hosts that were dropped names who agreed to the hosts added since", c do
    {_candidate, first} = requested(c, [@first])
    {:ok, _} = Promotions.approve(c.approver, first.id)
    {_candidate, dropped} = requested(c, [])
    {:ok, _} = Promotions.approve(c.approver, dropped.id)

    approver = person_fixture()
    bind_role(approver, "ehos.administrator")
    {_candidate, promotion} = requested(c, [@second])
    {:ok, _} = Promotions.approve(Scope.for_person(approver), promotion.id)

    assert holds?(c, c.caller_app)
    {:ok, [request]} = Agreements.requests(c.admin, c.service_app, c.production)
    assert request.application_by == approver.email
    assert [{:allowed, nil, %{"callers" => %{"agreed" => [agreed]}}}] = approvals(promotion.id)
    assert agreed == c.caller_app.id
  end

  test "the review of an application that starts to ask for the service shows its hosts", c do
    {_candidate, first} = requested(c, [@first])
    {:ok, _} = Promotions.approve(c.approver, first.id)

    name = "ledger-#{System.unique_integer([:positive])}"
    candidate = candidate(c, name, caller_manifest(name, c.service))
    {:ok, promotion} = Promotions.request(c.admin, name, candidate.id, c.production.name)

    assert {:ok, %{services_hosts: [%{service: service, hosts: hosts}], service_callers: nil}} =
             Promotions.review(c.approver, promotion.id)

    assert {service, hosts} == {c.service, ["api.office.example.org:443"]}
  end

  describe "the callers that a review of the service's promotion lists (#1645)" do
    test "are each application that asks or is agreed to there, with its service agreement", c do
      # An application that asks to call the service there, with no service agreement yet.
      asking = "aaa-#{System.unique_integer([:positive])}"
      {:ok, _} = promoted(c, asking, candidate(c, asking, caller_manifest(asking, c.service)))
      {_candidate, promotion} = requested(c, [])

      assert {:ok, %{service_callers: callers}} = Promotions.review(c.approver, promotion.id)

      assert callers == %{
               named: [
                 %{
                   application: asking,
                   asks: true,
                   deployed: true,
                   agreed: false,
                   holds: false,
                   application_side: :not_needed
                 },
                 %{
                   application: c.caller,
                   asks: true,
                   deployed: true,
                   agreed: true,
                   holds: true,
                   application_side: :not_needed
                 }
               ],
               others: nil
             }
    end

    test "name an application the reader may not open as D-132 names a reader", c do
      {_candidate, promotion} = requested(c, [])

      assert {:ok, %{service_callers: callers}} = Promotions.review(c.owner, promotion.id)
      assert callers == %{named: [], others: "an application you may not open"}

      # A reader who may approve for one caller sees that one by name, and the other once.
      later = second_caller(c)
      bind_role(c.owner.person, "ehos.process_owner", {:application, later.id})

      assert {:ok, %{service_callers: callers}} = Promotions.review(c.owner, promotion.id)

      assert callers == %{
               named: [
                 %{
                   application: later.name,
                   asks: true,
                   deployed: true,
                   agreed: true,
                   holds: true,
                   application_side: :not_needed
                 }
               ],
               others: "an application you may not open"
             }
    end

    test "are not listed once the promotion is decided", c do
      {_candidate, promotion} = requested(c, [])
      {:ok, _} = Promotions.approve(c.approver, promotion.id)

      assert {:ok, %{service_callers: nil}} = Promotions.review(c.approver, promotion.id)
    end

    test "are not shown to a reader who does not act in production", c do
      {candidate, promotion} = requested(c, [])
      reader = person_fixture()

      bind_role(
        reader,
        "ehos.process_owner",
        {:application, c.service_app.id, candidate.environment_id}
      )

      assert {:ok, %{there?: false, service_callers: nil}} =
               Promotions.review(Scope.for_person(reader), promotion.id)
    end
  end
end
