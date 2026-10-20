defmodule Ehos.PromotionsFourEyesTest do
  # D-105: an installation whose chart turns four eyes off lets the requester approve their own
  # promotion, and the approval says it was a self-approval. Not async: four eyes is the
  # application's configuration, which every test reads.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Mox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Deployments.ClusterMock
  alias Ehos.Environments
  alias Ehos.Environments.Templates
  alias Ehos.Promotions
  alias Ehos.Promotions.Promotion

  @moduletag evidence: "D-105"

  doctest Ehos.Promotions, only: [from_env!: 1]

  test "four eyes is configured from EHOS_PROMOTION_FOUR_EYES, and a mistyped value refused" do
    assert Promotions.from_env!(%{"EHOS_PROMOTION_FOUR_EYES" => "true"}) == [four_eyes: true]

    assert_raise ArgumentError,
                 ~s(EHOS_PROMOTION_FOUR_EYES must be true or false, not "no"),
                 fn ->
                   Promotions.from_env!(%{"EHOS_PROMOTION_FOUR_EYES" => "no"})
                 end
  end

  # D-128: a server given no setting runs without four eyes. The setup below restores it.
  @tag evidence: "D-128"
  test "four eyes is off when nothing turns it on" do
    Application.delete_env(:ehos, Promotions)

    refute Promotions.four_eyes?()
  end

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup do
    previous = Application.get_env(:ehos, Promotions)
    Application.put_env(:ehos, Promotions, four_eyes: false)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:ehos, Promotions, previous),
        else: Application.delete_env(:ehos, Promotions)
    end)

    stub(ClusterMock, :apply_application, fn _name -> :ok end)
    stub(ClusterMock, :apply_deployment, fn _spec -> :ok end)
    stub(Environments.ClusterMock, :environment_status, fn _name -> {:error, :not_found} end)
    stub(Environments.ClusterMock, :apply_environment, fn _environment -> :ok end)

    # One person who administers the installation, as in a company of one.
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    production = environment_fixture(%{type: "production"})
    default_binding_fixture(production, resource_fixture(serves: :production))
    {:ok, _version, :created} = Applications.submit_manifest(admin, File.read!(@v2))

    {:ok, template} = Templates.create(admin, %{"name" => "solo"})
    {:ok, _} = Templates.bind(admin, template, resource_fixture(serves: :non_production))

    {:ok, ephemeral} =
      Environments.create_ephemeral(admin, %{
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
end
