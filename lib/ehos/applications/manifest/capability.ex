defmodule Ehos.Applications.Manifest.Capability do
  @moduledoc """
  A capability in an application manifest: a declared command, named `<application>.<command>`
  (D-15, D-32). From `ehos.manifest/v2` it may instead be a declared query or a declared recording,
  named the same way, and then carries `query` or `record` in place of `command` (D-73).
  """

  use Ecto.Schema

  import Ecto.Changeset

  alias Ehos.Applications.Manifest.Strict

  @type t :: %__MODULE__{}

  @identifier ~r/\A[a-z][a-z0-9_]*\z/

  # The declaration a capability is derived from, one per capability (D-73). v1 knows commands only.
  @declarations %{
    "ehos.manifest/v1" => [:command],
    "ehos.manifest/v2" => [:command, :query, :record]
  }

  @primary_key false
  embedded_schema do
    field :name, :string
    field :command, :string
    field :query, :string
    field :record, :string
    field :label, :string
    field :process, :string
    field :principals, {:array, :string}
  end

  @doc false
  @spec changeset(t(), map(), String.t() | nil, String.t()) :: Ecto.Changeset.t()
  def changeset(capability, params, application, schema) do
    declarations = Map.get(@declarations, schema, [:command])
    known = ~w(name label process principals) ++ Enum.map(declarations, &Atom.to_string/1)

    capability
    |> cast(params, [:name, :label, :process, :principals | declarations])
    |> Strict.refuse_unknown(params, known, schema)
    |> validate_required([:name, :label, :principals])
    |> validate_one_declaration(declarations)
    |> validate_declarations(declarations)
    |> validate_name(application, declarations)
    |> validate_length(:principals, min: 1)
    |> Strict.refuse_null(:principals)
    |> Strict.validate_each_format(:principals, @identifier, "is not a principal kind")
    |> Strict.if_field_valid(
      :principals,
      &Strict.validate_each_length(&1, :principals, "a kind", Strict.max_name())
    )
    |> Strict.validate_unique(:principals)
  end

  @doc "The declaration a valid capability is derived from: `{:command | :query | :record, name}`."
  @spec declaration(t()) :: {:command | :query | :record, String.t()}
  def declaration(%__MODULE__{command: command}) when is_binary(command), do: {:command, command}
  def declaration(%__MODULE__{query: query}) when is_binary(query), do: {:query, query}
  def declaration(%__MODULE__{record: record}) when is_binary(record), do: {:record, record}

  # v1 keeps its refusal: a capability without `command` is missing it. v2 names the three.
  defp validate_one_declaration(changeset, [:command]), do: validate_required(changeset, :command)

  defp validate_one_declaration(changeset, declarations) do
    case Enum.filter(declarations, &(get_field(changeset, &1) != nil)) do
      [_one] ->
        changeset

      [] ->
        add_error(changeset, :command, "one of command, query or record is required")

      [_first | _more] = given ->
        add_error(
          changeset,
          hd(given),
          "only one of command, query or record, not #{Enum.join(given, " and ")}"
        )
    end
  end

  defp validate_declarations(changeset, declarations) do
    Enum.reduce(declarations, changeset, fn field, changeset ->
      changeset
      |> validate_format(field, @identifier,
        message: "must be lowercase letters, digits and underscores, starting with a letter"
      )
      |> Strict.if_field_valid(field, &validate_length(&1, field, max: Strict.max_name()))
    end)
  end

  # The name repeats the declaration under the application's namespace, and nothing else (C-2). It
  # is checked only against a valid declaration, which the refusal then repeats.
  defp validate_name(changeset, application, declarations) do
    declared =
      Enum.find_value(declarations, fn field ->
        value = get_field(changeset, field)
        if value && Strict.field_valid?(changeset, field), do: {field, value}
      end)

    validate_change(changeset, :name, fn :name, name ->
      name_errors(name, application, declared)
    end)
  end

  defp name_errors(name, application, {field, value}) when is_binary(application) do
    expected = "#{application}.#{value}"

    if name == expected,
      do: [],
      else: [name: "must be #{expected}: the application's namespace and the #{field}"]
  end

  defp name_errors(_name, _application, _declared), do: []
end
