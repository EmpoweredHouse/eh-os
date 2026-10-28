defmodule Ehos.Promotions.Promotion do
  @moduledoc """
  A promotion of a candidate to one production environment (D-105).

  A candidate is a deployment `active` in an ephemeral environment of its application. The
  promotion keeps what its approval binds to: the candidate's image, by digest, its manifest
  version and both of that manifest's digests, and `in_force_digest`, the digest of the version in
  force in production when it was requested, or nil for none. `in_force_deployment` is
  production's deployment in force then, the newest pending, starting or active (D-65), which its
  review compares the candidate with (D-146, #1015); nil when no deployment was in force, and for a promotion asked
  for before it was kept.

  Its state is `requested` until it is decided, once:

  - `approved`, when production's deployment was decided from it, which `deployment` names, with
    who approved it (`decided_by`), whether four eyes held (`four_eyes`), and whether the approver
    was the candidate's deployer or the requester (`self_approved`);
  - `refused`, when an approver declined it, with their `reason`;
  - `withdrawn`, by its requester, by a newer request for the same application and production
    environment, or when its candidate stopped being active, with the `reason`.

  A promotion asked for as a break on purpose (D-132) keeps its `break_reason`, and in
  `breaks_readers` the applications there whose subscriptions it broke when it was requested.
  """

  use Ecto.Schema

  alias Ehos.Accounts.Principal
  alias Ehos.Applications.{Application, ManifestVersion}
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments.Environment

  @type t :: %__MODULE__{}

  @states [:requested, :approved, :refused, :withdrawn]

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "promotions" do
    belongs_to :application, Application
    belongs_to :candidate, Deployment
    belongs_to :environment, Environment
    belongs_to :manifest_version, ManifestVersion
    field :image, :string
    field :image_digest, :string
    field :manifest_digest, :string
    field :authority_digest, :string
    field :in_force_digest, :string
    belongs_to :in_force_deployment, Deployment
    field :state, Ecto.Enum, values: @states
    field :reason, :string
    # D-132: why it breaks its readers on purpose, and whose subscriptions it broke when asked.
    field :break_reason, :string
    field :breaks_readers, {:array, :binary_id}, default: []
    belongs_to :requested_by, Principal
    belongs_to :decided_by, Principal
    field :decided_at, :utc_datetime_usec
    field :four_eyes, :boolean
    field :self_approved, :boolean
    belongs_to :deployment, Deployment

    timestamps(type: :utc_datetime_usec)
  end

  @doc "The states a promotion moves through (D-105)."
  @spec states() :: [atom()]
  def states, do: @states
end
