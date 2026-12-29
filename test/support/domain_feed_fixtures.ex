defmodule Ehos.DomainFeedFixtures do
  @moduledoc """
  An application in a production environment whose deployments carry domain graph documents, each
  activated in the domain feed (D-EI), and a check that an answer is what the `ei` role's API
  description says.
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  import Ecto.Query, only: [from: 2]
  import ExUnit.Assertions, only: [flunk: 1]

  alias Ehos.Deployments.Deployment
  alias Ehos.DomainFeed
  alias Ehos.DomainFeed.Activation
  alias Ehos.EiExport
  alias Ehos.EiExportFixtures
  alias Ehos.Landscape
  alias Ehos.Repo

  @document "priv/openapi/ehos.ei/v1.json" |> File.read!() |> Jason.decode!()

  @doc """
  A feed: an application named `name`, submitted by `administrator`, in a production environment
  of its own named `environment`, as `Ehos.DomainFeed` takes it, with the manifest version its
  deployments run.
  """
  def feed(
        administrator,
        name \\ "feed#{System.unique_integer([:positive])}",
        environment \\ "prod-#{System.unique_integer([:positive])}"
      ) do
    version =
      Ehos.AuthorityFixtures.submit_manifest!(
        administrator,
        Ehos.AuthorityFixtures.rename_manifest(Ehos.AuthorityFixtures.manifest_fixture(), name)
      )

    environment =
      Ehos.AuthorityFixtures.environment_fixture(%{
        name: environment,
        type: "production"
      })

    %{
      application_id: version.application_id,
      environment_id: environment.id,
      application: name,
      environment: environment.name,
      version: version,
      administrator: administrator
    }
  end

  @doc """
  The domain graph document of `feed`'s application with its one context called `label`, and
  `change` applied to it, as a deployment brings it.
  """
  def graph(feed, label, change \\ & &1) do
    context = %{
      "id" => "context:Ledger.Domain:bookkeeping",
      "label" => label,
      "name" => "bookkeeping",
      "source" => nil,
      "subdomain" => "subdomain:Ledger.Domain:core",
      "terms" => []
    }

    feed.application
    |> Ehos.GraphDocumentFixtures.domain_graph([], [])
    |> Jason.decode!()
    |> put_in(["nodes", "context"], [context])
    |> change.()
    |> Jason.encode!()
  end

  @doc """
  A deployment of `feed`'s application carrying `documents`, the bytes of each, active, and its
  activation recorded as the transaction that activates it records it.
  """
  def activated(feed, documents) do
    deployment = deployment(feed, documents)

    :inserted =
      DomainFeed.activate(%{
        deployment_id: deployment.id,
        application_id: feed.application_id,
        environment_id: feed.environment_id,
        image: deployment.image,
        graph: documents != [],
        activated_at: DateTime.utc_now(),
        backfilled: false
      })

    Repo.get_by!(Activation, deployment_id: deployment.id)
  end

  @doc "A deployment of `feed`'s application carrying `documents`, in `state`."
  def deployment(feed, documents, state \\ :active) do
    digest = "sha256:" <> Base.encode16(:crypto.strong_rand_bytes(32), case: :lower)

    deployment =
      Repo.insert!(%Deployment{
        application_id: feed.application_id,
        environment_id: feed.environment_id,
        manifest_version_id: feed.version.id,
        image: "registry.example/#{feed.application}@" <> digest,
        image_digest: digest,
        manifest_digest: feed.version.digest,
        authority_digest: "sha256:" <> String.duplicate("0", 64),
        names: [],
        object: "#{feed.application}-#{feed.environment}",
        spec: %{},
        state: state,
        deployed_by_id: feed.administrator.id
      })

    {:ok, set} = Landscape.read(feed.application, documents)
    :ok = Landscape.keep(deployment, set)
    deployment
  end

  @doc """
  Makes the deployment `id` of `feed`'s application one that brought an export document, so that
  the role `ei` gives out the feed; with `:refused`, one whose document EHOS refused, and with
  `:none`, one that brought none.
  """
  def exports(feed, id, export \\ :exported) do
    {1, _} =
      Repo.update_all(from(d in Deployment, where: d.id == ^id), set: brought(feed, export))

    :ok
  end

  defp brought(feed, :exported) do
    document = EiExportFixtures.export_document(%{"application" => feed.application})
    {:ok, kept} = EiExport.read(EiExportFixtures.export_bytes(document), feed.application)
    [ei_export_document_id: EiExport.keep(feed.application_id, kept), ei_export_refusal: nil]
  end

  defp brought(_feed, :refused),
    do: [ei_export_document_id: nil, ei_export_refusal: ["export document: refused"]]

  defp brought(_feed, :none), do: [ei_export_document_id: nil, ei_export_refusal: nil]

  @doc "The version the feed shows of `activation`'s deployment."
  def version(%Activation{image: image}) do
    [_repository, hex] = String.split(image, "@sha256:")
    "sha256:" <> String.slice(hex, 0, 12)
  end

  @doc "The name the feed gives the item of `activation`."
  def item(feed, %Activation{deployment_id: id}),
    do: "#{feed.environment}/#{feed.application}/#{id}"

  @doc """
  Fails unless `value`, as JSON, is what the `ei` role's API description's schema `name` allows.
  """
  def assert_described(value, name) do
    root =
      %{"$defs" => @document["components"]["schemas"], "$ref" => "#/$defs/#{name}"}
      |> JSON.encode!()
      |> String.replace("#/components/schemas/", "#/$defs/")
      |> JSON.decode!()
      |> Ehos.JsonSchema.ecma()
      |> JSV.build!(formats: true)

    case JSV.validate(value |> Jason.encode!() |> Jason.decode!(), root) do
      {:ok, _valid} -> :ok
      {:error, error} -> flunk("#{name}: #{inspect(JSV.normalize_error(error))}")
    end
  end
end
