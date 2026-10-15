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

  # D-56's variables, and libpq's, which a secret given as `NAME` in upper case would collide with.
  @reserved_prefixes ~w(ehos_ database_ phx_ otel_ pg)
  @reserved_names ~w(secret_key_base)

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

  @doc "Whether `name` is one a secret may have: a lowercase word that is not one of D-56's."
  @spec name_valid?(term()) :: boolean()
  def name_valid?(name) when is_binary(name) do
    name =~ ~r/\A[a-z][a-z0-9_]{0,62}\z/ and name not in @reserved_names and
      not String.starts_with?(name, @reserved_prefixes)
  end

  def name_valid?(_name), do: false

  @doc "Why a name is refused, for a person."
  @spec name_rule() :: String.t()
  def name_rule do
    "a lowercase word of at most 63 letters, digits and underscores, starting with a letter, " <>
      "and not one EHOS gives every workload (ehos_*, database_*, phx_*, otel_*, pg*, secret_key_base)"
  end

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
