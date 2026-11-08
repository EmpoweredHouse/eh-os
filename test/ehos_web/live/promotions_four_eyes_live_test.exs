defmodule EhosWeb.PromotionsFourEyesLiveTest do
  # D-128 (#765): an installation without four eyes says so on a promotion's own page, read from
  # its review, as the list says it from its overview.
  use EhosWeb.ConnCase, async: true, group: :ledger_application

  import Ecto.Query
  import Hammox
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Deployments
  alias Ehos.Deployments.{ClusterMock, Deployment}
  alias Ehos.Environments
  alias Ehos.Environments.Templates
  alias Ehos.Promotions
  alias Ehos.Repo

  @moduletag evidence: "D-128"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup do
    mock_four_eyes(false)

    mock_deploy()
    mock_environment_status({:error, :not_found})
    mock_apply_environment()

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    production = environment_fixture(%{type: "production"})
    default_binding_fixture(production, resource_fixture(serves: :production))
    {:ok, _version, :created} = Applications.submit_manifest(admin, File.read!(@v2))

    template = "sandbox-#{System.unique_integer([:positive])}"
    {:ok, created} = Templates.create(admin, %{"name" => template})

    {:ok, _} =
      Ehos.Resources.bind_template(admin, created, resource_fixture(serves: :non_production))

    {:ok, ephemeral} =
      Ehos.EnvironmentLifecycle.create_ephemeral(admin, %{
        "name" => "try-#{System.unique_integer([:positive])}",
        "application" => "ledger",
        "template" => template
      })

    {:ok, candidate} = Deployments.deploy(admin, ephemeral, @image, File.read!(@v2))
    Repo.update_all(from(d in Deployment, where: d.id == ^candidate.id), set: [state: :active])
    {:ok, promotion} = Promotions.request(admin, "ledger", candidate.id, production.name)

    %{administrator: administrator, promotion: promotion}
  end

  test "a promotion's page says four eyes is off, opened at its own address", c do
    {:ok, view, _html} =
      build_conn()
      |> log_in_person(c.administrator)
      |> live(~p"/applications/ledger/promotions/#{c.promotion.id}")

    assert has_element?(view, "#promotion-review")
    assert has_element?(view, "#four-eyes-off")
  end

  test "the list says four eyes is off, from its overview", c do
    {:ok, view, _html} =
      build_conn() |> log_in_person(c.administrator) |> live(~p"/applications/ledger/promotions")

    assert has_element?(view, "#four-eyes-off")
  end

  defp mock_four_eyes(on?), do: stub(Ehos.Installation.SettingsMock, :four_eyes?, fn -> on? end)

  defp mock_deploy do
    stub(ClusterMock, :apply_application, fn _name -> :ok end)
    stub(ClusterMock, :apply_deployment, fn _spec -> :ok end)
  end

  defp mock_environment_status(status),
    do: stub(Environments.ClusterMock, :environment_status, fn _name -> status end)

  defp mock_apply_environment,
    do: stub(Environments.ClusterMock, :apply_environment, fn _environment -> :ok end)
end
