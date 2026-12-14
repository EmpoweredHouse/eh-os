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
      scope: Scope.for_person(reader)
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

  test "counts nothing a person may not read the deployments of", c do
    deployment!(c, c.production, :active, "1")
    preview!(c.application)
    log_reader = person_fixture()
    bind_role(log_reader, "ehos.log_reader", {:application, c.application.id})

    for scope <- [Scope.for_person(log_reader), nil] do
      assert Deployments.facts(scope, [c.application.id]) == %{
               c.application.id => %{in_production: [], previews: 0, last_deployed_at: nil}
             }
    end
  end

  test "reads each fact once, whatever the number of applications", c do
    others = for _ <- 1..3, do: application!()
    deployment!(c, c.production, :active, "1")

    {_facts, one} = queries(fn -> Deployments.facts(c.scope, [c.application.id]) end)

    {_facts, four} =
      queries(fn ->
        Deployments.facts(c.scope, [c.application.id | Enum.map(others, & &1.id)])
      end)

    assert length(four) == length(one)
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

  # The sources of the queries the test's own process makes while `fun` runs.
  defp queries(fun) do
    id = {__MODULE__, make_ref()}
    :ok = :telemetry.attach(id, [:ehos, :repo, :query], &__MODULE__.query/4, {self(), id})

    try do
      {fun.(), sources(id, [])}
    after
      :telemetry.detach(id)
    end
  end

  @doc false
  def query(_event, _measurements, metadata, {test, id}) do
    if self() == test, do: send(test, {id, metadata.source})
  end

  defp sources(id, read) do
    receive do
      {^id, source} -> sources(id, [source | read])
    after
      0 -> read
    end
  end
end
