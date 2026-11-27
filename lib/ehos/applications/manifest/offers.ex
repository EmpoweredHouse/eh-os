defmodule Ehos.Applications.Manifest.Offers do
  @moduledoc """
  What an `ehos.manifest/v2` offers: its capabilities and the roles made of them, which v1 holds
  at its top level, validated as v1's are (D-52), and from v10 the integration events it publishes
  (D-41).
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Ehos.Applications.Manifest.{Capability, Publication, Role, Strict}

  @type t :: %__MODULE__{}

  # How many of the other roles on a cycle of grant rules a refusal names.
  @named 3
  @max_publications 100

  @primary_key false
  embedded_schema do
    embeds_many :capabilities, Capability
    embeds_many :roles, Role
    embeds_many :publishes, Publication
  end

  @doc "The most integration events a manifest may publish."
  @spec max_publications() :: pos_integer()
  def max_publications, do: @max_publications

  defp keys(schema),
    do:
      if(Strict.events?(schema),
        do: ~w(capabilities roles publishes),
        else: ~w(capabilities roles)
      )

  @doc false
  @spec changeset(t(), map(), String.t() | nil, String.t()) :: Ecto.Changeset.t()
  def changeset(offers, params, application, schema) do
    params = Strict.as_the_schema_has_them(params, arrays: keys(schema), objects: [])

    offers
    |> cast(params, [])
    |> Strict.refuse_unknown(params, keys(schema), schema)
    |> cast_declarations(application, schema)
    |> cast_publications(application, schema)
  end

  defp cast_publications(changeset, application, schema) do
    if Strict.events?(schema) do
      changeset
      |> cast_embed(:publishes, with: &Publication.changeset(&1, &2, application, schema))
      |> Strict.validate_unique_names(:publishes)
      |> validate_publications_count()
    else
      changeset
    end
  end

  defp validate_publications_count(changeset) do
    case changeset |> get_field(:publishes) |> length() do
      count when count > @max_publications ->
        add_error(
          changeset,
          :publishes,
          "lists #{count} publications; at most #{@max_publications} are accepted"
        )

      _count ->
        changeset
    end
  end

  @doc false
  # D-175: the offers of a utility service, which offers no capability and no role. Each list is
  # left out or empty; one that holds anything is refused whole, as a key the service may not give,
  # and none of its entries is read.
  @spec none(t(), map(), String.t()) :: Ecto.Changeset.t()
  def none(offers, params, schema) do
    params = Strict.as_the_schema_has_them(params, arrays: keys(schema), objects: [])

    offers
    |> cast(params, [])
    |> Strict.refuse_unknown(params, keys(schema), schema)
    |> offers_nothing(params, "capabilities", "offers no capability")
    |> offers_nothing(params, "roles", "offers no role")
    |> offers_nothing(params, "publishes", "publishes no event", schema)
  end

  # A key the version does not have is refused as unknown already.
  defp offers_nothing(changeset, params, key, what, schema) do
    if key in keys(schema),
      do: offers_nothing(changeset, params, key, what),
      else: changeset
  end

  defp offers_nothing(changeset, params, key, what) do
    if params[key] in [nil, []],
      do: changeset,
      else:
        add_error(
          changeset,
          String.to_existing_atom(key),
          "is not for a utility service, which #{what}: remove it"
        )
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

    # D-112: a role's rule names other roles, so it is checked against every role's name and
    # rule, as the document has them, before each role is cast.
    rules = grant_rules(changeset.params["roles"])

    changeset
    |> cast_embed(:roles,
      required: true,
      required_message: "must declare at least one role",
      with: &Role.changeset(&1, &2, application, declared, schema, rules)
    )
    |> Strict.validate_unique_names(:capabilities)
    |> Strict.validate_unique_names(:roles)
  end

  # The roles the document declares, and for each role on a cycle of rules a few of the others
  # it shares one with and how many there are: a role its holders may grant that may grant it
  # back, directly or through others, would let a holder grant their own role, which a rule naming
  # itself may not (D-112). Only a few are named, so that a ring of thousands of roles costs as
  # much as reading them, not a list of all the others for each.
  defp grant_rules(roles) when is_list(roles) do
    declared = for %{"name" => name} when is_binary(name) <- roles, into: MapSet.new(), do: name

    edges =
      for %{"name" => name, "may_grant" => granted} when is_binary(name) and is_list(granted) <-
            roles,
          role <- granted,
          is_binary(role) and role != name and MapSet.member?(declared, role),
          uniq: true,
          do: {name, role}

    %{names: declared, cycles: cycles(edges)}
  end

  defp grant_rules(_roles), do: %{names: MapSet.new(), cycles: %{}}

  defp cycles([]), do: %{}

  defp cycles(edges) do
    graph = :digraph.new()

    try do
      for {from, to} <- edges do
        :digraph.add_vertex(graph, from)
        :digraph.add_vertex(graph, to)
        :digraph.add_edge(graph, from, to)
      end

      for component <- :digraph_utils.cyclic_strong_components(graph),
          first = component |> Enum.sort() |> Enum.take(@named + 1),
          others = length(component) - 1,
          role <- component,
          into: %{},
          do: {role, {first |> List.delete(role) |> Enum.take(@named), others}}
    after
      :digraph.delete(graph)
    end
  end
end
