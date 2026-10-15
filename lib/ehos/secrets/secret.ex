defmodule Ehos.Secrets.Secret do
  @moduledoc """
  What EHOS keeps of a secret people supply (D-99, D-103): whose it is, where, its name, the path
  of its value in OpenBao and the version now current. Never the value.

  A secret is an application's, either in one environment or as a template's default for that
  application, which an ephemeral environment made from the template resolves to when it has no
  value of its own (D-98).
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Ehos.Applications.Application
  alias Ehos.Environments.{Environment, Template}
  alias Ehos.Secrets.Version

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  @foreign_key_type :binary_id
  schema "secrets" do
    belongs_to :application, Application
    belongs_to :environment, Environment
    belongs_to :template, Template
    field :name, :string
    field :path, :string
    field :current_version, :integer
    has_many :versions, Version

    timestamps(type: :utc_datetime)
  end

  @doc "Whether `name` is one a secret may have: `Ehos.Cluster.SecretStore.name?/1`."
  @spec name_valid?(term()) :: boolean()
  defdelegate name_valid?(name), to: Ehos.Cluster.SecretStore, as: :name?

  @doc "Why a name is refused, for a person."
  @spec name_rule() :: String.t()
  defdelegate name_rule(), to: Ehos.Cluster.SecretStore

  @doc false
  @spec changeset(t(), map()) :: Ecto.Changeset.t()
  def changeset(secret, attrs) do
    secret
    |> change(attrs)
    |> check_constraint(:name, name: :name_is_a_word)
    |> unique_constraint(:name, name: :secrets_environment_index)
    |> unique_constraint(:name, name: :secrets_template_index)
    |> unique_constraint(:path)
  end
end
