defmodule Ehos.Promotions.WaitingMailTest do
  # D-151: a request that makes a promotion mails the people it waits for, the nearest first, never
  # its requester; asking again for the same sends nothing.
  use Ehos.DataCase, async: true, group: :ledger_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Hammox

  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Applications
  alias Ehos.Deployments
  alias Ehos.Deployments.{ClusterMock, Deployment}
  alias Ehos.Environments
  alias Ehos.Environments.Templates
  alias Ehos.Promotions
  alias Ehos.Promotions.WaitingMail

  @moduletag evidence: "D-151"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  # Production runs the candidate's authority already, so a process owner alone may approve it
  # (D-119).
  setup do
    mock_apply_application_ok()
    mock_apply_deployment_ok()
    mock_environment_status_not_found()
    mock_apply_environment_ok()

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)

    production = environment_fixture(%{type: "production"})
    default_binding_fixture(production, resource_fixture(serves: :production))
    {:ok, version, :created} = Applications.submit_manifest(admin, File.read!(@v2))
    {:ok, _} = put_in_force(admin, version, production)
    application = Repo.get!(Ehos.Applications.Application, version.application_id)

    developer = person_fixture()
    bind_role(developer, "ehos.application_administrator", {:application, application.id})
    owner = person_fixture()
    bind_role(owner, "ehos.process_owner", {:application, application.id})

    name = "sandbox-#{System.unique_integer([:positive])}"
    {:ok, template} = Templates.create(admin, %{"name" => name})

    {:ok, _} =
      Ehos.Resources.bind_template(admin, template, resource_fixture(serves: :non_production))

    {:ok, ephemeral} =
      Ehos.EnvironmentLifecycle.create_ephemeral(Scope.for_person(developer), %{
        "name" => "try-#{System.unique_integer([:positive])}",
        "application" => "ledger",
        "template" => name
      })

    {:ok, candidate} =
      Deployments.deploy(Scope.for_person(developer), ephemeral, @image, File.read!(@v2))

    Repo.update_all(from(d in Deployment, where: d.id == ^candidate.id), set: [state: :active])

    %{
      administrator: administrator,
      developer: developer,
      owner: owner,
      production: production,
      candidate: candidate
    }
  end

  defp request(c, person) do
    {:ok, promotion} =
      Promotions.request(Scope.for_person(person), "ledger", c.candidate.id, c.production.name)

    promotion
  end

  defp disable(person),
    do:
      Repo.update_all(from(p in Person, where: p.id == ^person.id),
        set: [disabled_at: DateTime.utc_now(:second)]
      )

  test "a request mails the process owner, not its requester nor an administrator", c do
    promotion = request(c, c.developer)

    assert_receive {:email, email}, 2_000
    assert email.to == [{"", c.owner.email}]
    assert email.subject =~ "ledger waits for your approval in "
    assert email.text_body =~ WaitingMail.review_url("ledger", promotion.id)
    refute_receive {:email, _another}, 500
  end

  test "an administrator is mailed when no process owner may approve it", c do
    disable(c.owner)
    request(c, c.developer)

    assert_receive {:email, email}, 2_000
    assert email.to == [{"", c.administrator.email}]
    refute_receive {:email, _another}, 500
  end

  # The mail works out whom to tell after the request returned, and four eyes is read before, on
  # the requesting process: a second read, in the task, finds no expectation and mails nobody.
  test "four eyes is read once, as the mail starts, not while it is sent", c do
    mock_four_eyes_read_once()
    request(c, c.developer)

    assert_receive {:email, email}, 2_000
    assert email.to == [{"", c.owner.email}]
  end

  test "asking again for the same candidate sends nothing more", c do
    promotion = request(c, c.developer)
    assert_receive {:email, _email}, 2_000

    assert request(c, c.developer).id == promotion.id
    refute_receive {:email, _again}, 500
  end

  # Without four eyes the requester may approve it, so it does not wait for nobody near.
  test "a requester who may approve it on the application keeps the administrators unmailed", c do
    mock_four_eyes(false)
    bind_role(c.developer, "ehos.process_owner", {:application, c.candidate.application_id})
    disable(c.owner)
    promotion = request(c, c.developer)

    # Asked of the rule itself, so a task that failed is not taken for nobody to tell.
    assert WaitingMail.recipients(promotion) == []
    refute_receive {:email, _email}, 500
  end

  test "with four eyes, a requester who holds it on the application cannot, so administrators are mailed",
       c do
    bind_role(c.developer, "ehos.process_owner", {:application, c.candidate.application_id})
    disable(c.owner)
    request(c, c.developer)

    assert_receive {:email, email}, 2_000
    assert email.to == [{"", c.administrator.email}]
  end

  # Nor do they keep the administrators from being told.
  test "someone who has never signed in is not mailed, at an address nobody confirmed", c do
    Repo.update_all(from(p in Person, where: p.id == ^c.owner.id), set: [confirmed_at: nil])
    request(c, c.developer)

    assert_receive {:email, email}, 2_000
    assert email.to == [{"", c.administrator.email}]
    refute_receive {:email, _another}, 500
  end

  test "a requester who is the only one who may approve it mails nobody", c do
    disable(c.owner)
    promotion = request(c, c.administrator)

    assert WaitingMail.recipients(promotion) == []
    refute_receive {:email, _email}, 500
  end

  test "the review's address is a page of the console" do
    %URI{path: path} = URI.parse(WaitingMail.review_url("ledger", Ecto.UUID.generate()))

    assert %{route: "/applications/:name/promotions/:id"} =
             Phoenix.Router.route_info(EhosWeb.Router, "GET", path, "localhost")
  end

  defp mock_four_eyes(on?), do: stub(Ehos.Installation.SettingsMock, :four_eyes?, fn -> on? end)

  defp mock_apply_application_ok,
    do: stub(ClusterMock, :apply_application, fn _name -> :ok end)

  defp mock_apply_deployment_ok, do: stub(ClusterMock, :apply_deployment, fn _spec -> :ok end)

  defp mock_environment_status_not_found,
    do: stub(Environments.ClusterMock, :environment_status, fn _name -> {:error, :not_found} end)

  defp mock_apply_environment_ok,
    do: stub(Environments.ClusterMock, :apply_environment, fn _environment -> :ok end)

  defp mock_four_eyes_read_once,
    do: expect(Ehos.Installation.SettingsMock, :four_eyes?, 1, fn -> true end)
end
