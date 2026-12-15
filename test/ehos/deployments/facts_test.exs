defmodule Ehos.Deployments.FactsTest do
  # #2366: what the lists of applications show of each one: what runs in production, the open
  # previews and the last deployment, one query for each fact.
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.{Application, ManifestVersion}
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments.{Environment, Template}

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    application = application!()
    production = environment_fixture(%{name: unique("prod"), type: "production"})
    reader = person_fixture()
    bind_role(reader, "ehos.application_administrator", {:application, application.id})

    %{
      administrator: administrator,
      application: application,
      production: production,
      scope: Scope.for_person(reader),
      administrator_scope: Scope.for_person(administrator)
    }
  end

  test "says the image in force in production, the open previews and the last deployment", c do
    deployment!(c, c.production, :superseded, "1")
    active = deployment!(c, c.production, :active, "2")
    preview = preview!(c.application)
    preview!(c.application)
    previewed = deployment!(c, preview, :failed, "3")

    assert Deployments.facts(c.scope, [c.application.id]) == %{
             c.application.id => %{
               in_production: [%{environment: c.production.name, image: active.image}],
               previews: 2,
               last_deployed_at: previewed.inserted_at
             }
           }
  end

  test "says nothing runs, no previews and no deployment for an application never deployed", c do
    assert Deployments.facts(c.scope, [c.application.id]) == %{
             c.application.id => %{in_production: [], previews: 0, last_deployed_at: nil}
           }
  end

  test "leaves out a failed deployment from what runs, and a removed preview from the count", c do
    deployment!(c, c.production, :failed, "1")

    preview!(c.application)
    |> Ecto.Changeset.change(removed_at: DateTime.utc_now(:second))
    |> Repo.update!()

    assert %{in_production: [], previews: 0} =
             Deployments.facts(c.scope, [c.application.id])[c.application.id]
  end

  test "says nothing of an application to a person who may read none of its deployments", c do
    deployment!(c, c.production, :active, "1")
    preview!(c.application)
    log_reader = person_fixture()
    bind_role(log_reader, "ehos.log_reader", {:application, c.application.id})

    for scope <- [Scope.for_person(log_reader), nil] do
      assert Deployments.facts(scope, [c.application.id]) == %{c.application.id => nil}
    end
  end

  # #2501: a fact of a kind of environment the reader reaches none of is said as nothing known.
  test "says nothing of production to a person bound in a preview, and counts their preview", c do
    deployment!(c, c.production, :active, "1")
    preview = preview!(c.application)
    preview!(c.application)
    previewed = deployment!(c, preview, :active, "2")

    # Later than the preview's, in production, where this deployer may not read.
    c.production
    |> then(&deployment!(c, &1, :failed, "3"))
    |> Ecto.Changeset.change(inserted_at: DateTime.add(previewed.inserted_at, 1, :hour))
    |> Repo.update!()

    deployer = person_fixture()

    bind_role(
      deployer,
      "ehos.application_administrator",
      {:application, c.application.id, preview.id}
    )

    assert Deployments.facts(Scope.for_person(deployer), [c.application.id]) == %{
             c.application.id => %{
               in_production: nil,
               previews: 1,
               last_deployed_at: previewed.inserted_at
             }
           }
  end

  test "says what runs in production to a person bound there, and nothing of the previews", c do
    active = deployment!(c, c.production, :active, "1")
    preview!(c.application)
    deployer = bound!(c, c.production)

    assert Deployments.facts(deployer, [c.application.id]) == %{
             c.application.id => %{
               in_production: [%{environment: c.production.name, image: active.image}],
               previews: nil,
               last_deployed_at: active.inserted_at
             }
           }
  end

  test "says nothing is deployed to a person bound in a production environment with none", c do
    deployer = bound!(c, c.production)

    assert Deployments.facts(deployer, [c.application.id]) == %{
             c.application.id => %{in_production: [], previews: nil, last_deployed_at: nil}
           }
  end

  test "says nothing of production to a person bound in a removed production environment", c do
    removed = environment_fixture(%{name: unique("prod"), type: "production"})
    deployer = bound!(c, removed)
    removed |> Ecto.Changeset.change(removed_at: DateTime.utc_now(:second)) |> Repo.update!()
    deployment!(c, c.production, :active, "1")

    assert Deployments.facts(deployer, [c.application.id]) == %{
             c.application.id => %{in_production: nil, previews: nil, last_deployed_at: nil}
           }
  end

  test "counts a removed environment in the last deployment, not a copy in another's preview",
       c do
    removed = preview!(c.application)
    deployed = deployment!(c, removed, :active, "1")
    removed |> Ecto.Changeset.change(removed_at: DateTime.utc_now(:second)) |> Repo.update!()

    # D-188: a copy of the application in another application's preview is that one's.
    copy =
      application!()
      |> preview!()
      |> then(&deployment!(c, &1, :active, "2"))
      |> Ecto.Changeset.change(inserted_at: DateTime.add(deployed.inserted_at, 1, :hour))
      |> Repo.update!()

    assert copy.inserted_at > deployed.inserted_at

    assert Deployments.facts(c.scope, [c.application.id]) == %{
             c.application.id => %{
               in_production: [],
               previews: 0,
               last_deployed_at: deployed.inserted_at
             }
           }
  end

  test "reads each fact once, whatever the number of applications", c do
    others = for _ <- 1..3, do: application!()
    deployment!(c, c.production, :active, "1")

    for other <- others do
      deployment!(%{c | application: other}, c.production, :active, "2")
      preview!(other)
    end

    {_facts, one} = Ehos.Queries.made(fn -> Deployments.facts(c.scope, [c.application.id]) end)

    {facts, four} =
      Ehos.Queries.made(fn ->
        Deployments.facts(c.administrator_scope, [c.application.id | Enum.map(others, & &1.id)])
      end)

    assert Enum.all?(
             Map.values(facts),
             &match?(%{in_production: [_], last_deployed_at: %DateTime{}}, &1)
           )

    assert one != []
    assert length(four) == length(one)
  end

  test "reads which environments are production only for a person bound in one of them", c do
    {_facts, whole} = Ehos.Queries.made(fn -> Deployments.facts(c.scope, [c.application.id]) end)
    deployer = bound!(c, c.production)
    {_facts, bound} = Ehos.Queries.made(fn -> Deployments.facts(deployer, [c.application.id]) end)

    assert {Enum.count(whole, &(&1 == "environments")),
            Enum.count(bound, &(&1 == "environments"))} ==
             {1, 2}

    # The read answers the environments asked for, not every production environment.
    environment_fixture(%{name: unique("prod"), type: "production"})
    assert Ehos.Environments.production_ids([c.production.id]) == [c.production.id]
  end

  defp bound!(c, environment) do
    person = person_fixture()

    bind_role(
      person,
      "ehos.application_administrator",
      {:application, c.application.id, environment.id}
    )

    Scope.for_person(person)
  end

  defp unique(prefix), do: "#{prefix}#{System.unique_integer([:positive])}"

  defp application!, do: Repo.insert!(%Application{name: unique("facts")})

  defp preview!(application) do
    Repo.insert!(%Environment{
      name: unique("pr"),
      type: :ephemeral,
      application_id: application.id,
      template_id: Repo.insert!(%Template{name: unique("facts")}).id,
      expires_at: DateTime.add(DateTime.utc_now(:second), 1, :day)
    })
  end

  defp deployment!(c, environment, state, tag) do
    version =
      Repo.insert!(%ManifestVersion{
        application_id: c.application.id,
        digest: "sha256:" <> String.duplicate(tag, 64),
        authority_digest: "sha256:" <> String.duplicate("0", 64),
        canonical: "{}",
        submitted_by_id: c.administrator.id
      })

    Repo.insert!(%Deployment{
      application_id: c.application.id,
      environment_id: environment.id,
      manifest_version_id: version.id,
      image: "registry.example/facts@sha256:" <> String.duplicate(tag, 64),
      image_digest: "sha256:" <> String.duplicate(tag, 64),
      manifest_digest: "sha256:" <> String.duplicate("0", 64),
      authority_digest: "sha256:" <> String.duplicate("0", 64),
      names: [],
      object: "#{c.application.name}-#{environment.name}",
      state: state,
      deployed_by_id: c.administrator.id
    })
  end
end
