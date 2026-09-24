defmodule Ehos.Environments.Environment do
  @moduledoc """
  An environment: a separate instance of the platform, with its own data, credentials and
  policies (ARCHITECTURE.md §5.2). Its row in the governance database is what a binding's scope
  and a credential's audience name.

  The name is a DNS label, because it is also the `EhosEnvironment`'s `metadata.name` and part of
  a credential's audience, `<application>/<environment>` (D-33). The type is one of the
  `EhosEnvironment` types (D-28).
  """

  use Ecto.Schema

  import Ecto.Changeset

  @type t :: %__MODULE__{}

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "environments" do
    field :name, :string
    field :type, Ecto.Enum, values: [:production, :ephemeral]

    timestamps(type: :utc_datetime)
  end

  @doc "A changeset that creates an environment."
  @spec create_changeset(t(), map()) :: Ecto.Changeset.t()
  def create_changeset(environment, attrs) do
    environment
    |> cast(attrs, [:name, :type])
    |> validate_required([:name, :type])
    |> validate_length(:name, max: 63)
    |> validate_format(:name, ~r/\A[a-z0-9]([-a-z0-9]*[a-z0-9])?\z/,
      message:
        "must be lowercase letters, digits and dashes, starting and ending with a letter or digit"
    )
    |> unique_constraint(:name)
    |> check_constraint(:name, name: :name_is_a_dns_label)
  end
end
