defmodule Ehos.Applications.VersionInForce do
  @moduledoc """
  Which version of an application's manifest is in force in an environment (D-32). Its roles are
  what a binding in that environment means.
  """

  use Ecto.Schema

  alias Ehos.Applications.{Application, ManifestVersion}
  alias Ehos.Authority.Principal
  alias Ehos.Environments.Environment

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "versions_in_force" do
    belongs_to :application, Application
    belongs_to :environment, Environment
    belongs_to :manifest_version, ManifestVersion
    belongs_to :activated_by, Principal
    field :activated_at, :utc_datetime
    # D-228: how many times its version changed, which a trigger of the database counts.
    field :writes, :integer, default: 0
  end
end
