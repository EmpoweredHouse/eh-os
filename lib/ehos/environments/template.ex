defmodule Ehos.Environments.Template do
  @moduledoc """
  What an ephemeral environment is made from (D-98): the installation's, named, with a default
  resource for each kind of need (`Ehos.Environments.TemplateBinding`), never one serving
  production (D-57), and the seed profile an application's seed is run with.

  At most one template is the installation's default, used when a request names none. A removed
  template keeps its row, which the environments made from it name, and frees its name.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Ehos.Environments.TemplateBinding

  @type t :: %__MODULE__{}

  @max_name_length 63

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "environment_templates" do
    field :name, :string
    field :seed_profile, :string
    field :default, :boolean, default: false
    field :removed_at, :utc_datetime

    has_many :bindings, TemplateBinding

    timestamps(type: :utc_datetime)
  end

  @doc "The longest name a template may have."
  @spec max_name_length() :: pos_integer()
  def max_name_length, do: @max_name_length

  @doc "A changeset that creates a template from its `name`, `seed_profile` and `default`."
  @spec create_changeset(t(), map()) :: Ecto.Changeset.t()
  def create_changeset(template, attrs) do
    template
    |> cast(attrs, [:name, :seed_profile, :default])
    |> validate_required([:name, :default])
    |> validate_length(:name, max: @max_name_length)
    |> validate_format(:name, ~r/\A[a-z0-9]([-a-z0-9]*[a-z0-9])?\z/,
      message:
        "must be lowercase letters, digits and dashes, starting and ending with a letter or digit"
    )
    |> unique_constraint(:name,
      name: :environment_templates_name_index,
      message: "is already a template's name"
    )
    |> check_constraint(:name, name: :name_is_a_label)
    |> profile()
  end

  @doc "A changeset that changes a template's `seed_profile` and whether it is the default."
  @spec update_changeset(t(), map()) :: Ecto.Changeset.t()
  def update_changeset(template, attrs) do
    template
    |> cast(attrs, [:seed_profile, :default])
    |> validate_required([:default])
    |> profile()
  end

  # A profile is handed to the application's seed as a variable's value (D-98): a plain word.
  defp profile(changeset) do
    changeset
    |> validate_length(:seed_profile, max: 63)
    |> validate_format(:seed_profile, ~r/\A[a-z0-9_]+\z/,
      message: "must be lowercase letters, digits and underscores"
    )
    |> check_constraint(:seed_profile, name: :seed_profile_is_a_word)
    |> unique_constraint(:default,
      name: :environment_templates_default_index,
      message: "another template became the default meanwhile"
    )
  end
end
