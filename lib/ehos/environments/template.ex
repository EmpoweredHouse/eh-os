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

  alias Ehos.Cluster.Quota
  alias Ehos.Environments.{Ephemeral, TemplateBinding}

  @type t :: %__MODULE__{}

  @max_name_length 63

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "environment_templates" do
    field :name, :string
    field :seed_profile, :string
    field :default, :boolean, default: false
    # D-98: a quota merged over the chart's ephemeral one, key by key, and limits replacing its
    # own; nil for the chart's.
    field :quota, :map
    field :limits, {:array, :map}
    field :removed_at, :utc_datetime

    has_many :bindings, TemplateBinding

    timestamps(type: :utc_datetime)
  end

  @doc "The longest name a template may have."
  @spec max_name_length() :: pos_integer()
  def max_name_length, do: @max_name_length

  @doc """
  A changeset that creates a template from its `name`, `seed_profile`, `default`, and its own
  `quota` and `limits`, if any.
  """
  @spec create_changeset(t(), map()) :: Ecto.Changeset.t()
  def create_changeset(template, attrs) do
    template
    |> cast(attrs, [:name, :seed_profile, :default, :quota, :limits])
    |> validate_required([:name, :default])
    |> validate_length(:name, max: @max_name_length)
    # #989: the console's /templates/new is the form that creates one, never a template's page.
    |> validate_exclusion(:name, ["new"],
      message: "is reserved, the console's page for a new template"
    )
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

  @doc """
  A changeset that changes a template's `seed_profile`, whether it is the default, and its `quota`
  and `limits`, which nil gives back to the chart.
  """
  @spec update_changeset(t(), map()) :: Ecto.Changeset.t()
  def update_changeset(template, attrs) do
    template
    |> cast(attrs, [:seed_profile, :default, :quota, :limits])
    |> validate_required([:default])
    |> profile()
  end

  # A profile is handed to the application's seed as a variable's value (D-98): a plain word. A
  # quota and limits are held to the installation's ceiling as an environment made from the
  # template would get them, so no template can give one more than the chart allows.
  defp profile(changeset) do
    changeset
    |> resources()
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

  defp resources(%Ecto.Changeset{valid?: false} = changeset), do: changeset

  # Held to the ceiling only when the change gives them: a ceiling the chart lowered since never
  # stops a change to anything else. An empty quota or limits is the installation's, as nil.
  # Normalized first, so the stored quota sent again in another form, `10` for `"10"`, is no change.
  defp resources(changeset) do
    changeset =
      changeset
      |> update_change(:quota, &empty_as_nil(Quota.normalized(&1)))
      |> update_change(:limits, &empty_as_nil(Quota.normalized_limits(&1)))

    if changed?(changeset, :quota) or changed?(changeset, :limits),
      do: held_to_ceiling(changeset),
      else: changeset
  end

  defp held_to_ceiling(changeset) do
    with {:quota, {:ok, merged}} <- {:quota, Ephemeral.quota(get_field(changeset, :quota))},
         {:limits, {:ok, _limits}} <-
           {:limits, Ephemeral.limits(get_field(changeset, :limits), merged)} do
      changeset
    else
      {field, {:error, why}} -> add_error(changeset, field, why)
    end
  end

  defp empty_as_nil(empty) when empty in [%{}, []], do: nil
  defp empty_as_nil(given), do: given
end
