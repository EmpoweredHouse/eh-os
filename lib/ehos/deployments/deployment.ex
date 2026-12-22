defmodule Ehos.Deployments.Deployment do
  @moduledoc """
  A deployment: one application's image, by digest, with the manifest it was deployed with, in one
  environment, decided by a person, a pipeline or the governance plane (D-52).

  Its state follows D-53's lifecycle: `pending` from the decision until the governance plane has
  written its `EhosDeployment`, `activating` from then until the operator's status confirms it
  (`active`) or reports it stalled (`failed`), and `superseded` once a later deployment of the same
  application in the same environment is `active`. The decision records it `pending` and commits;
  the objects are written after, so no lock is held while the cluster is asked, and the deployment
  is then `activating`, or `failed` with the cluster's answer as its `failure`. The governance
  plane's poller (`Ehos.Deployments.Poller`) moves an activating one on from the status the
  operator writes, and writes the objects of a pending one whose writer died.

  `spec` is the spec the decision wrote to its `EhosDeployment`, with its own id as
  `deployment`, which the poller writes again exactly. A deployment decided before EHOS kept the
  spec has none.

  `names` are what its entries are called in the environment, `<application>` for `web` and
  `<application>-<entry>` otherwise, which no other application's there may be; `object` is its
  `EhosDeployment`'s name in `ehos-system`, `<application>-<environment>`, which no other pair's
  may be.

  `build` is the build it was made from, nil for one made from files: a promotion of it and its
  rotations keep it, as they keep its `source`.

  `from_template` is the environment template whose service entry made it, for a utility
  service's copy in a pull request preview (D-188); nil for any other. Its `deployed_by` is the
  entry's setter.
  """

  use Ecto.Schema

  alias Ehos.Applications.{Application, ManifestVersion}
  alias Ehos.Authority.Principal
  alias Ehos.Builds.Build
  alias Ehos.Environments.{Environment, Template}

  @type t :: %__MODULE__{}

  # D-100: withdrawn with its environment's teardown, which nothing replaced.
  @states [:pending, :activating, :active, :failed, :superseded, :withdrawn]

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "deployments" do
    belongs_to :application, Application
    belongs_to :environment, Environment
    belongs_to :manifest_version, ManifestVersion
    field :image, :string
    field :image_digest, :string
    field :manifest_digest, :string
    field :authority_digest, :string
    field :names, {:array, :string}
    field :object, :string
    field :state, Ecto.Enum, values: @states
    field :failure, :string
    field :spec, :map
    # D-68: the public JWK the operator last reported for the application's workload there.
    field :client_key, :map
    # D-123: the versions of the graph format its documents were of that EHOS did not read, each
    # once; the documents it carried are in `Ehos.Landscape`.
    field :graph_skipped_versions, {:array, :integer}, default: []
    # D-129: where it came from, `Ehos.Builds.Source`; never what is approved or compared.
    field :source, :map
    # D-146: the build it was made from, which its promotion and its rotations keep; nil for one
    # made from files.
    belongs_to :build, Build
    # D-214: the assistant document it carried, which its promotion and its rotations keep; nil
    # for one that brought none, which opens nothing to an assistant.
    belongs_to :assistant_document, Ehos.Assistants.AssistantDocument
    # D-EI: the export document it carried, which its promotion and its rotations keep; nil for
    # one that brought none or one EHOS refused, whose reasons `ei_export_refusal` keeps, and whose
    # export is paused.
    belongs_to :ei_export_document, Ehos.EiExport.ExportDocument
    field :ei_export_refusal, {:array, :string}
    belongs_to :deployed_by, Principal
    # D-110: the deployment identity a pipeline decided it through, for deployed_by; nil by hand.
    # A rotation keeps both of the deployment it replaces (#559).
    belongs_to :deployed_through, Principal
    # D-188: the environment template whose service entry made this copy of a utility service.
    belongs_to :from_template, Template
    # D-105: a production deployment decided from an approved promotion names it.
    has_one :promotion, Ehos.Deployments.Promotion, foreign_key: :deployment_id

    # Set by the database's clock, which an audit event's time also comes from, so a deployment
    # and a refusal are ordered by one clock in an application's history.
    field :inserted_at, :utc_datetime_usec, read_after_writes: true
    timestamps(type: :utc_datetime_usec, inserted_at: false)
  end

  # A deployment the cluster has, or is being given: the latest of these is the one in force. One
  # that failed left the objects of the one before it, and one superseded was never written or has
  # been replaced.
  @in_force [:pending, :activating, :active]

  @doc "The states a deployment moves through (D-53)."
  @spec states() :: [atom()]
  def states, do: @states

  @doc """
  The states of a deployment that may be in force: the latest of an application's deployments in
  an environment in one of these is (D-65).
  """
  @spec in_force() :: [atom()]
  def in_force, do: @in_force
end
