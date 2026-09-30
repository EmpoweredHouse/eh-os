defmodule Ehos.Environments.Environment do
  @moduledoc """
  An environment: a separate instance of the platform, with its own data, credentials and
  policies (ARCHITECTURE.md §5.2). Its row in the governance database is what a binding's scope
  and a credential's audience name.

  The name is a DNS label, because it is also the `EhosEnvironment`'s `metadata.name` and part of
  a credential's audience, `<application>/<environment>` (D-33), and at most 54 characters, since
  the operator makes the namespace `ehos-env-<name>` (D-55). The type is one of the
  `EhosEnvironment` types (D-28).

  A removed environment keeps its row, with `removed_at`, because the audit record names it (D-58).
  """

  use Ecto.Schema

  import Ecto.Changeset

  @type t :: %__MODULE__{}

  @max_name_length 54

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "environments" do
    field :name, :string
    field :type, Ecto.Enum, values: [:production, :ephemeral]
    field :removed_at, :utc_datetime

    timestamps(type: :utc_datetime)
  end

  @doc "The longest name an environment may have: 63 characters of a namespace less `ehos-env-`."
  @spec max_name_length() :: pos_integer()
  def max_name_length, do: @max_name_length

  @doc "A changeset that creates an environment."
  @spec create_changeset(t(), map()) :: Ecto.Changeset.t()
  def create_changeset(environment, attrs) do
    environment
    |> cast(attrs, [:name, :type])
    |> validate_required([:name, :type])
    |> validate_length(:name, max: @max_name_length)
    |> validate_format(:name, ~r/\A[a-z0-9]([-a-z0-9]*[a-z0-9])?\z/,
      message:
        "must be lowercase letters, digits and dashes, starting and ending with a letter or digit"
    )
    |> unique_constraint(:name, message: "is already an environment's name")
    |> check_constraint(:name, name: :name_is_a_dns_label)
    |> check_constraint(:name, name: :name_fits_a_namespace)
  end
end
