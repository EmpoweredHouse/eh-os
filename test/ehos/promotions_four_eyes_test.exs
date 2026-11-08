defmodule Ehos.PromotionsFourEyesTest do
  # D-105: an installation whose chart turns four eyes off lets the requester approve their own
  # promotion, and the approval says it was a self-approval.
  use Ehos.DataCase, async: true, group: :ledger_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Deployments.ClusterMock
  alias Ehos.Deployments.Promotion
  alias Ehos.Environments
  alias Ehos.Environments.Templates
  alias Ehos.Installation
  alias Ehos.Promotions

  @moduletag evidence: "D-105"

  test "four eyes is configured from EHOS_PROMOTION_FOUR_EYES, and a mistyped value refused" do
    assert Installation.from_env!(%{"EHOS_PROMOTION_FOUR_EYES" => "true"})[:four_eyes] == true

    assert_raise ArgumentError,
                 "EHOS_PROMOTION_FOUR_EYES must be true or false",
                 fn ->
                   Installation.from_env!(%{"EHOS_PROMOTION_FOUR_EYES" => "no"})
                 end
  end

  # D-128: a server given no setting runs without four eyes.
  @tag evidence: "D-128"
  test "four eyes is off when nothing turns it on" do
    assert Installation.from_env!(%{})[:four_eyes] == false
  end

  # #749: a server records the four eyes it enforces as it starts, when it differs from the last
  # one recorded, with what it was; the installation says since when it holds once a change is.
  @tag evidence: "D-128"
  test "a change of four eyes is recorded at the start that finds it, and only then" do
    assert Installation.four_eyes() == %{on: false, since: nil}

    assert Installation.record_four_eyes_at_start() == :ok
    assert Installation.record_four_eyes_at_start() == :ok
    assert [first] = settings_recorded()
    assert first.via == :governance and is_nil(first.actor_id)
    assert first.details == %{"four_eyes" => false, "was" => nil}
    # The first one says what it was then, not since when.
    assert Installation.four_eyes() == %{on: false, since: nil}

    mock_four_eyes(true)
    assert Installation.four_eyes() == %{on: true, since: nil}
    assert Installation.record_four_eyes() == {:changed, true, false}
    assert Installation.record_four_eyes() == {:unchanged, true}

    assert [^first, second] = settings_recorded()
    assert second.details == %{"four_eyes" => true, "was" => false}
    assert Installation.four_eyes() == %{on: true, since: second.occurred_at}
  end

  # #749: only the governance plane's own record is read back; one made otherwise, as a release
  # command could, neither hides a change nor says since when.
  @tag evidence: "D-128"
  test "a record of four eyes the governance plane did not make is not read back" do
    Audit.allowed!(Scope.release(), "installation.four_eyes",
      details: %{"four_eyes" => false, "was" => true}
    )

    assert Installation.four_eyes() == %{on: false, since: nil}
    assert Installation.record_four_eyes() == {:changed, false, nil}
  end

  defp settings_recorded do
    Repo.all(
      from e in Event,
        where: e.action == "installation.four_eyes",
        order_by: [asc: e.occurred_at, asc: e.id]
    )
  end

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup do
    mock_four_eyes(false)

    mock_apply_application_ok()
    mock_apply_deployment_ok()
    mock_environment_status_not_found()
    mock_apply_environment_ok()

    # One person who administers the installation, as in a company of one.
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    production = environment_fixture(%{type: "production"})
    default_binding_fixture(production, resource_fixture(serves: :production))
    {:ok, _version, :created} = Applications.submit_manifest(admin, File.read!(@v2))

    {:ok, template} = Templates.create(admin, %{"name" => "solo"})

    {:ok, _} =
      Ehos.Resources.bind_template(admin, template, resource_fixture(serves: :non_production))

    {:ok, ephemeral} =
      Ehos.EnvironmentLifecycle.create_ephemeral(admin, %{
        "name" => "solo-try",
        "application" => "ledger",
        "template" => "solo"
      })

    {:ok, deployment} = Deployments.deploy(admin, ephemeral, @image, File.read!(@v2))

    Repo.update_all(from(d in Ehos.Deployments.Deployment, where: d.id == ^deployment.id),
      set: [state: :active]
    )

    %{admin: admin, production: production, candidate: deployment}
  end

  test "lets the requester approve, and records the approval as a self-approval", c do
    {:ok, promotion} = Promotions.request(c.admin, "ledger", c.candidate.id, c.production.name)

    assert {:ok, %Promotion{state: :approved, four_eyes: false, self_approved: true}} =
             Promotions.approve(c.admin, promotion.id)

    assert [%Event{details: %{"self_approved" => true, "four_eyes" => false}}] =
             Repo.all(
               from e in Event,
                 where: e.action == "promotion.approve" and e.outcome == :allowed
             )
  end

  defp mock_four_eyes(on?), do: stub(Ehos.Installation.SettingsMock, :four_eyes?, fn -> on? end)

  defp mock_apply_application_ok,
    do: stub(ClusterMock, :apply_application, fn _name -> :ok end)

  defp mock_apply_deployment_ok, do: stub(ClusterMock, :apply_deployment, fn _spec -> :ok end)

  defp mock_environment_status_not_found,
    do: stub(Environments.ClusterMock, :environment_status, fn _name -> {:error, :not_found} end)

  defp mock_apply_environment_ok,
    do: stub(Environments.ClusterMock, :apply_environment, fn _environment -> :ok end)
end
