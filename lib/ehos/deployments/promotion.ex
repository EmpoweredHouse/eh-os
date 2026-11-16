defmodule Ehos.Deployments.Promotion do
  @moduledoc """
  A promotion of a candidate to one production environment (D-105).

  A candidate is a deployment `active` in an ephemeral environment of its application. The
  promotion keeps what its approval binds to: the candidate's image, by digest, its manifest
  version and both of that manifest's digests, and `in_force_digest`, the digest of the version in
  force in production when it was requested, or nil for none. `in_force_deployment` is
  production's deployment in force then, the newest pending, activating or active, which its review
  compares the candidate with; nil when no deployment was in force, and for a promotion asked for
  before it was kept.

  Its state is `requested` until it is decided, once:

  - `approved`, when production's deployment was decided from it, which `deployment` names, with
    who approved it (`decided_by`), whether four eyes held (`four_eyes`), and whether the approver
    was the candidate's deployer or the requester (`self_approved`);
  - `refused`, when an approver declined it, with their `reason`;
  - `withdrawn`, by its requester, by a newer request for the same application and production
    environment, or when its candidate stopped being active, with the `reason`.

  A promotion asked for as a break on purpose (D-132) keeps its `break_reason`, and in
  `breaks_readers` the applications there whose subscriptions it broke when it was requested.

  A promotion of a utility service that adds a host outside, or a port of one, to its version in
  force there keeps, when it is requested, the hosts it adds (`adds_hosts`, each `host:port`) and
  the applications with a service agreement there (`callers`), whose side its approval agrees for
  (D-175).

  The record is kept in `Ehos.Deployments`: a deployment names the promotion that brought it, and
  a candidate that stops being active withdraws its promotion in the same transaction
  (`Ehos.Deployments.withdraw_with_candidates/2`). Every decision about a promotion is
  `Ehos.Promotions`'.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Ehos.Applications.{Application, ManifestVersion}
  alias Ehos.Authority.Principal
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments.Environment

  @type t :: %__MODULE__{}

  @states [:requested, :approved, :refused, :withdrawn]

  # What a row keeps of a person's reason, in code points.
  @max_reason_length 1024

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
    # D-175: the hosts a utility service's promotion adds, and its callers there, when asked.
    field :adds_hosts, {:array, :string}, default: []
    field :callers, {:array, :binary_id}, default: []
    belongs_to :requested_by, Principal
    belongs_to :decided_by, Principal
    field :decided_at, :utc_datetime_usec
    field :four_eyes, :boolean
    field :self_approved, :boolean
    belongs_to :deployment, Deployment

    timestamps(type: :utc_datetime_usec)
  end

  @doc """
  A reason a person gives, as the `field` it is kept in: `:reason`, why an approver refused, or
  `:break_reason`, why a request breaks its readers on purpose (D-132). It is text of 1 to 1024
  code points, not only spaces, with no NUL byte, which PostgreSQL cannot keep.
  """
  @spec reason_changeset(:reason | :break_reason, term()) :: Ecto.Changeset.t()
  def reason_changeset(field, reason) when field in [:reason, :break_reason] do
    %__MODULE__{}
    |> cast(%{field => reason}, [field])
    |> validate_required([field])
    |> validate_length(field, min: 1, max: @max_reason_length, count: :codepoints)
    |> validate_change(field, fn ^field, text ->
      if Ehos.Text.storable?(text), do: [], else: [{field, "is not text"}]
    end)
  end

  @doc "The states a promotion moves through (D-105)."
  @spec states() :: [atom()]
  def states, do: @states

  @doc "Where the promotion acts: its application in its production environment."
  @spec scope(t()) :: {:application, Ecto.UUID.t(), Ecto.UUID.t()}
  def scope(%__MODULE__{application_id: application_id, environment_id: environment_id}),
    do: {:application, application_id, environment_id}
end
