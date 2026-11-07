defmodule Ehos.DomainsFixtures do
  @moduledoc """
  What the tests of mapped domains (D-155, #1371) build on: an application of a unique name, with
  a deployment in force in a production environment that serves a public entry, inserted as the
  poller leaves an active one, since a production deployment is otherwise reached only through a
  promotion (D-105); and the installation's settings for public certificates.
  """

  import Ehos.AuthorityFixtures

  alias Ehos.Deployments.Deployment
  alias Ehos.Repo

  @ledger "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  @doc "The values of the installation's DNS records the tests check against: the server's address."
  @spec values() :: Ehos.Installation.Domain.values()
  def values, do: Ehos.DNSZone.values("ehos.test")

  @doc """
  Stubs the installation's settings: public certificates with the values of `values/0`, and
  `allowed` as the domains a person may map.
  """
  @spec public_installation([String.t()]) :: :ok
  def public_installation(allowed \\ ["client.example"]) do
    Hammox.stub(Ehos.Installation.SettingsMock, :domain_records, fn -> values() end)
    Hammox.stub(Ehos.Installation.SettingsMock, :allowed_domains, fn -> allowed end)
    :ok
  end

  @doc """
  The ledger of the tests, renamed to a unique name and submitted by `person`, with an active
  deployment in `environment` whose spec serves `serves` and names `sign_in` in its `signIn`, when
  given. Returns the application.
  """
  @spec deployed!(Ehos.Accounts.Person.t(), Ehos.Environments.Environment.t(), keyword()) ::
          Ehos.Applications.Application.t()
  def deployed!(person, environment, opts \\ []) do
    name = Keyword.get(opts, :name, "app#{System.unique_integer([:positive])}")

    version =
      @ledger
      |> File.read!()
      |> Jason.decode!()
      |> rename_manifest_v2(name)
      |> then(&submit_manifest!(person, &1))

    serves = Keyword.get(opts, :serves, [%{"name" => "web", "port" => 4000, "public" => true}])

    spec =
      case Keyword.fetch(opts, :sign_in) do
        {:ok, named} -> %{"serves" => serves, "signIn" => %{"applications" => named}}
        :error -> %{"serves" => serves}
      end

    Repo.insert!(%Deployment{
      application_id: version.application_id,
      environment_id: environment.id,
      manifest_version_id: version.id,
      image: @image,
      image_digest: "sha256:" <> String.duplicate("a", 64),
      manifest_digest: version.digest,
      authority_digest: version.authority_digest,
      names: [name],
      object: "#{name}-#{environment.name}",
      state: :active,
      spec: spec,
      deployed_by_id: person.id
    })

    version.application
  end

  @doc "A production environment of a unique name."
  @spec production_fixture() :: Ehos.Environments.Environment.t()
  def production_fixture, do: environment_fixture(%{type: "production"})
end
