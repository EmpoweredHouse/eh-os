defmodule Ehos.Applications.SubscriptionGrant do
  @moduledoc """
  Since when a grant of a subscription is in force (D-226): an engine consumer of an event that the
  version in force of an application subscribes with in an environment, from the time a version
  with that grant was put in force, or the first of an unbroken run of versions with it. It names
  the version in force that last carried the grant. The governance plane writes the time into the
  subscriber's `EhosDeployment`, and the operator starts the durable consumer there.

  D-228: it names the count of its version in force's changes it was written at (`writes`), which
  tells whether another writer changed the version since. A revoked grant keeps its row, marked
  `revoked`, with its last time, so that a grant given again starts later.
  """

  use Ecto.Schema

  alias Ehos.Applications.{Application, ManifestVersion, VersionInForce}
  alias Ehos.Environments.Environment

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "subscription_grants" do
    belongs_to :version_in_force, VersionInForce
    belongs_to :application, Application
    belongs_to :environment, Environment
    field :event, :string
    field :engine_consumer, :string
    field :since, :utc_datetime_usec
    belongs_to :manifest_version, ManifestVersion
    field :writes, :integer, default: 0
    field :revoked, :boolean, default: false
  end
end
