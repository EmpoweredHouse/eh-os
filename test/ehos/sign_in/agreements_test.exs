defmodule Ehos.SignIn.AgreementsTest do
  # D-64, D-70: application B's side agrees that the pages of another application's workload may
  # get credentials for B. Declaring is asking: nothing is agreed until someone who could deploy B
  # there agrees, only to a request in force, and each agreement and withdrawal is recorded.
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Mox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Audit.Event
  alias Ehos.Deployments
  alias Ehos.Deployments.ClusterMock
  alias Ehos.Environments.Environment
  alias Ehos.SignIn.{Agreement, Agreements}

  @moduletag evidence: "D-70"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)
  @later "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("b", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    production = environment_fixture(%{type: "production"})
    default_binding_fixture(production, resource_fixture(serves: :production))

    ClusterMock
    |> stub(:apply_application, fn _name -> :ok end)
    |> stub(:apply_deployment, fn _spec -> :ok end)

    {:ok, _tax} = Deployments.deploy(admin, production, @image, manifest("tax", nil))
    tax = Applications.get_application_by_name("tax")

    # Someone who may deploy tax in production, and nothing of ledger.
    tax_side = person_fixture()
    bind_role(tax_side, "ehos.application_administrator", {:application, tax.id, production.id})

    %{admin: admin, production: production, tax: tax, tax_side: Scope.for_person(tax_side)}
  end

  # An ehos.manifest/v2 for `name`, with `sign_in` when given.
  defp manifest(name, sign_in) do
    @v2
    |> File.read!()
    |> Jason.decode!()
    |> rename_manifest_v2(name)
    |> Map.put("ehos_yaml", "ehos.yaml/v2")
    |> then(&if(sign_in, do: Map.put(&1, "sign_in", sign_in), else: &1))
    |> Jason.encode!()
  end

  defp ledger_asks(c, applications, image \\ @image) do
    {:ok, deployment} =
      Deployments.deploy(
        c.admin,
        c.production,
        image,
        manifest("ledger", %{"applications" => applications})
      )

    deployment
  end

  # The operator's status for a deployment, available and running its digest: the poller makes it
  # active, and the one before it superseded.
  defp activate(deployment) do
    Deployments.reconcile(
      %{
        deployment.object => %{
          "metadata" => %{"name" => deployment.object, "generation" => 1},
          "spec" => deployment.spec,
          "status" => %{
            "deployment" => deployment.id,
            "image" => deployment.image_digest,
            "conditions" => [
              %{"type" => "Available", "status" => "True", "reason" => "Available"},
              %{"type" => "Progressing", "status" => "True", "reason" => "Done", "message" => "."}
            ]
          }
        }
      },
      pending_after: 30_000
    )
  end

  defp events(action),
    do: Repo.all(from e in Event, where: e.action == ^action, order_by: e.occurred_at)

  test "a deployment that names another application asks, and is agreed to by its side", c do
    ledger_asks(c, ["tax"])

    assert {:ok, [%{client: "ledger", asks: true, agreement: nil, by: nil}]} =
             Agreements.requests(c.tax_side, c.tax, c.production)

    ledger = Applications.get_application_by_name("ledger")
    assert Agreements.agreed(ledger.id, c.production.id) == []

    assert {:ok, %Agreement{} = agreement} =
             Agreements.agree(c.tax_side, "ledger", c.tax, c.production)

    assert agreement.agreed_by_id == c.tax_side.person.id
    assert Agreements.agreed(ledger.id, c.production.id) == ["tax"]

    assert {:ok, [%{client: "ledger", asks: true, agreement: %Agreement{}, by: by}]} =
             Agreements.requests(c.tax_side, c.tax, c.production)

    assert by == c.tax_side.person.email

    assert [event] = events("sign_in.agree")
    assert event.outcome == :allowed
    assert event.capability == "ehos.application.deploy"
    assert event.application_id == c.tax.id
    assert event.environment_id == c.production.id

    assert event.details == %{
             "client_id" => "ledger/#{c.production.name}",
             "application" => "tax",
             "environment" => c.production.name
           }

    # Agreed again: the same agreement, recorded again.
    assert {:ok, %Agreement{id: id}} = Agreements.agree(c.tax_side, "ledger", c.tax, c.production)
    assert id == agreement.id
    assert length(events("sign_in.agree")) == 2
  end

  test "someone who could not deploy the application there is refused, and recorded", c do
    ledger_asks(c, ["tax"])
    ledger = Applications.get_application_by_name("ledger")

    # Ledger's own administrator in production, and tax's in another environment.
    ledger_side = person_fixture()

    bind_role(
      ledger_side,
      "ehos.application_administrator",
      {:application, ledger.id, c.production.id}
    )

    staging = environment_fixture(%{type: "ephemeral"})
    elsewhere = person_fixture()
    bind_role(elsewhere, "ehos.application_administrator", {:application, c.tax.id, staging.id})

    for person <- [ledger_side, elsewhere] do
      scope = Scope.for_person(person)
      assert Agreements.agree(scope, "ledger", c.tax, c.production) == {:error, :forbidden}
      assert Agreements.withdraw(scope, "ledger", c.tax, c.production) == {:error, :forbidden}
    end

    assert Agreements.agree(nil, "ledger", c.tax, c.production) == {:error, :forbidden}
    assert Agreements.agreed(ledger.id, c.production.id) == []

    assert [_, _, _] = refused = events("sign_in.agree")
    assert Enum.all?(refused, &(&1.outcome == :refused and &1.reason == "forbidden"))
    assert [_, _] = events("sign_in.withdraw")

    # Nor may they see what is asked of tax there.
    assert Agreements.requests(Scope.for_person(ledger_side), c.tax, c.production) ==
             {:error, :forbidden}
  end

  test "nothing is agreed to that a deployment in force does not ask for", c do
    # Ledger deployed without naming tax, an application that does not exist, and one asked in
    # another environment only.
    ledger_asks(c, [])

    for client <- ["ledger", "nobody", String.duplicate("x", 200), "ledger\0", "LEDGER", <<255>>] do
      assert Agreements.agree(c.tax_side, client, c.tax, c.production) ==
               {:error, :not_requested}
    end

    assert [_, _, %Event{details: details}, _, _, _] = refused = events("sign_in.agree")
    assert Enum.all?(refused, &(&1.reason == "not_requested"))
    # What the console sent is cut before it is kept (D-46).
    assert String.length(details["client_id"]) <= 64 + 1 + String.length(c.production.name)
    assert {:ok, []} = Agreements.requests(c.tax_side, c.tax, c.production)
  end

  test "a later deployment that names another application asks again, and its list waits", c do
    ledger_asks(c, [])
    assert {:ok, []} = Agreements.requests(c.tax_side, c.tax, c.production)

    ledger_asks(c, ["tax"], @later)

    assert {:ok, [%{client: "ledger", asks: true, agreement: nil}]} =
             Agreements.requests(c.tax_side, c.tax, c.production)
  end

  test "an agreement outlives a deployment that no longer names it, and is withdrawn", c do
    c |> ledger_asks(["tax"]) |> activate()
    {:ok, _} = Agreements.agree(c.tax_side, "ledger", c.tax, c.production)

    # While a later deployment that drops tax rolls out, the pages served still ask.
    later = ledger_asks(c, [], @later)

    assert {:ok, [%{client: "ledger", asks: true, agreement: %Agreement{}}]} =
             Agreements.requests(c.tax_side, c.tax, c.production)

    activate(later)

    # Listed, so tax's side sees what it has given, and can take it back.
    assert {:ok, [%{client: "ledger", asks: false, agreement: %Agreement{}}]} =
             Agreements.requests(c.tax_side, c.tax, c.production)

    assert {:ok, %Agreement{}} = Agreements.withdraw(c.tax_side, "ledger", c.tax, c.production)
    assert {:ok, []} = Agreements.requests(c.tax_side, c.tax, c.production)

    assert Agreements.withdraw(c.tax_side, "ledger", c.tax, c.production) == {:error, :not_found}
    assert [allowed, refused] = events("sign_in.withdraw")
    assert {allowed.outcome, refused.outcome, refused.reason} == {:allowed, :refused, "not_found"}
  end

  test "nothing is agreed in an environment removed", c do
    ledger_asks(c, ["tax"])

    Repo.update_all(from(e in Environment, where: e.id == ^c.production.id),
      set: [removed_at: DateTime.utc_now()]
    )

    assert Agreements.agree(c.tax_side, "ledger", c.tax, c.production) == {:error, :not_found}
  end
end
