defmodule Ehos.Deployments.Deployment do
  @moduledoc """
  A deployment: one application's image, by digest, with the manifest it was deployed with, in one
  environment, decided by a person (D-52).

  Its state follows D-53's lifecycle: `pending` from the decision until the governance plane has
  written its `EhosDeployment`, `activating` from then until the operator's status confirms it
  (`active`) or reports it stalled (`failed`), and `superseded` once a later deployment of the same
  application in the same environment is `active`. The decision writes the object inside its own
  transaction, so a deployment is recorded `activating`; step 7 moves it on.

  `names` are what its entries are called in the environment, `<application>` for `web` and
  `<application>-<entry>` otherwise (D-55), which no other application's there may be.
  """

  use Ecto.Schema

  alias Ehos.Accounts.Principal
  alias Ehos.Applications.{Application, ManifestVersion}
  alias Ehos.Environments.Environment

  @type t :: %__MODULE__{}

  @states [:pending, :activating, :active, :failed, :superseded]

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
    field :state, Ecto.Enum, values: @states
    belongs_to :deployed_by, Principal

    timestamps(type: :utc_datetime)
  end

  @doc "The states a deployment moves through (D-53)."
  @spec states() :: [atom()]
  def states, do: @states
end
