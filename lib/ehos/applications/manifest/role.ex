defmodule Ehos.Applications.Manifest.Role do
  @moduledoc """
  A role in an application manifest: a named set of the same manifest's capabilities, which EHOS
  binds to principals (D-31).

  From `ehos.manifest/v5` a role may carry `may_grant`, the other roles of the same manifest a
  person who holds it may grant through the application (D-112). It never names the role itself,
  nor a role whose rule leads back to it, and, since it names only roles the manifest declares,
  never a platform role or another application's.
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Ehos.Applications.Manifest.Strict

  @type t :: %__MODULE__{}

  @primary_key false
  embedded_schema do
    field :name, :string
    field :label, :string
    field :capabilities, {:array, :string}
    field :may_grant, {:array, :string}
  end

  # D-112: the versions in which a role may carry a grant rule.
  @grant_rules ~w(ehos.manifest/v5 ehos.manifest/v6 ehos.manifest/v7 ehos.manifest/v8
                  ehos.manifest/v9 ehos.manifest/v10 ehos.manifest/v11)

  @doc false
  @spec changeset(
          t(),
          map(),
          String.t() | nil,
          MapSet.t(String.t()),
          String.t(),
          %{
            names: MapSet.t(String.t()),
            cycles: %{String.t() => {[String.t()], non_neg_integer()}}
          }
        ) :: Ecto.Changeset.t()
  def changeset(role, params, application, declared, schema, rules) do
    fields = if schema in @grant_rules, do: [:may_grant], else: []

    role
    |> cast(params, [:name, :label, :capabilities | fields])
    |> Strict.refuse_unknown(
      params,
      ~w(name label capabilities) ++ Enum.map(fields, &Atom.to_string/1),
      schema
    )
    |> validate_required([:name, :label, :capabilities])
    |> Strict.validate_label()
    |> validate_name(application)
    |> validate_length(:capabilities, min: 1)
    |> Strict.refuse_null(:capabilities)
    |> Strict.validate_unique(:capabilities)
    |> validate_change(:capabilities, fn :capabilities, capabilities ->
      for capability <- capabilities,
          is_binary(capability) and not MapSet.member?(declared, capability) do
        {:capabilities, "names #{capability}, which this manifest does not declare"}
      end
    end)
    |> validate_grant_rule(rules)
  end

  # D-112: only other roles of the same manifest, each once, and none that may grant this one back.
  defp validate_grant_rule(changeset, %{names: roles, cycles: cycles}) do
    name = get_field(changeset, :name)

    changeset
    |> Strict.refuse_null(:may_grant)
    |> Strict.validate_unique(:may_grant)
    |> validate_change(:may_grant, fn :may_grant, granted ->
      for role <- granted, is_binary(role), reason = grant_refusal(role, name, roles), do: reason
    end)
    |> validate_change(:may_grant, fn :may_grant, _granted ->
      case Map.get(cycles, name) do
        nil -> []
        {named, count} -> [may_grant: "is on a cycle of grant rules with #{others(named, count)}"]
      end
    end)
  end

  # The others on a role's cycle of grant rules: the first by name, and how many more.
  defp others(named, count) when count > length(named),
    do: "#{Enum.join(named, ", ")} and #{count - length(named)} more"

  defp others(named, _count), do: Enum.join(named, ", ")

  defp grant_refusal(role, role, _roles), do: {:may_grant, "names the role itself"}

  defp grant_refusal(role, _name, roles) do
    unless MapSet.member?(roles, role),
      do: {:may_grant, "names #{role}, which this manifest does not declare as a role"}
  end

  @doc """
  The form of a role's name in `application`'s namespace: `<application>.` and a lowercase letter,
  then lowercase letters, digits and underscores. Its length is held apart, to `Strict.max_name/1`.
  """
  @spec name_format(String.t()) :: Regex.t()
  def name_format(application),
    do: ~r/\A#{Regex.escape(application <> ".")}[a-z][a-z0-9_]*\z/

  defp validate_name(changeset, nil), do: changeset

  defp validate_name(changeset, application) do
    namespace = application <> "."

    changeset
    |> validate_format(:name, name_format(application),
      message: "must be #{application}.<name>, in lowercase letters, digits and underscores"
    )
    # D-48: the part after the namespace is at most as long as a command.
    |> Strict.if_field_valid(
      :name,
      &validate_length(&1, :name,
        max: Strict.max_name(application),
        message: "must be at most #{Strict.max_name()} characters after #{namespace}"
      )
    )
  end
end
