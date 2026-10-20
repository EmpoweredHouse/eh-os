defmodule Ehos.Applications.Manifest.Offers do
  @moduledoc """
  What an `ehos.manifest/v2` offers: its capabilities and the roles made of them, which v1 holds
  at its top level, validated as v1's are (D-52).
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Ehos.Applications.Manifest.{Capability, Role, Strict}

  @type t :: %__MODULE__{}

  @primary_key false
  embedded_schema do
    embeds_many :capabilities, Capability
    embeds_many :roles, Role
  end

  @doc false
  @spec changeset(t(), map(), String.t() | nil, String.t()) :: Ecto.Changeset.t()
  def changeset(offers, params, application, schema) do
    params = Strict.as_the_schema_has_them(params, arrays: ~w(capabilities roles), objects: [])

    offers
    |> cast(params, [])
    |> Strict.refuse_unknown(params, ~w(capabilities roles), schema)
    |> cast_declarations(application, schema)
  end

  @doc false
  # The capabilities and roles of a changeset that has both, as v1 has them at its top level and
  # v2 under `offers`: at least one of each, no name twice, and every role's capabilities declared.
  @spec cast_declarations(Ecto.Changeset.t(), String.t() | nil, String.t()) :: Ecto.Changeset.t()
  def cast_declarations(changeset, application, schema) do
    changeset =
      cast_embed(changeset, :capabilities,
        required: true,
        required_message: "must declare at least one capability",
        with: &Capability.changeset(&1, &2, application, schema)
      )

    # A set, because every role's capabilities are looked up in it: a list made a manifest of
    # thousands of capabilities and roles naming them cost seconds.
    declared =
      changeset
      |> get_field(:capabilities)
      |> Enum.map(& &1.name)
      |> Enum.reject(&is_nil/1)
      |> MapSet.new()

    # D-112: a role's rule names other roles, so it is checked against every role's name, as the
    # document has them, before each role is cast.
    roles = role_names(changeset.params["roles"])

    changeset
    |> cast_embed(:roles,
      required: true,
      required_message: "must declare at least one role",
      with: &Role.changeset(&1, &2, application, declared, schema, roles)
    )
    |> Strict.validate_unique_names(:capabilities)
    |> Strict.validate_unique_names(:roles)
  end

  defp role_names(roles) when is_list(roles),
    do: for(%{"name" => name} when is_binary(name) <- roles, into: MapSet.new(), do: name)

  defp role_names(_roles), do: MapSet.new()
end
