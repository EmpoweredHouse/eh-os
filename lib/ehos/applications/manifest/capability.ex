defmodule Ehos.Applications.Manifest.Capability do
  @moduledoc """
  A capability in an application manifest: a declared command, named `<application>.<command>`
  (D-32). From `ehos.manifest/v2` it may instead be a declared query or a declared recording,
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
    "ehos.manifest/v2" => [:command, :query, :record],
    "ehos.manifest/v3" => [:command, :query, :record],
    "ehos.manifest/v4" => [:command, :query, :record],
    "ehos.manifest/v5" => [:command, :query, :record],
    "ehos.manifest/v6" => [:command, :query, :record],
    "ehos.manifest/v7" => [:command, :query, :record],
    "ehos.manifest/v8" => [:command, :query, :record],
    "ehos.manifest/v9" => [:command, :query, :record],
    "ehos.manifest/v10" => [:command, :query, :record],
    "ehos.manifest/v11" => [:command, :query, :record]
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
    given = given(params, declarations)

    capability
    |> cast(params, [:name, :label, :process, :principals | declarations])
    |> Strict.refuse_unknown(params, known, schema)
    |> validate_required([:name, :label, :principals])
    |> Strict.validate_label()
    # Before the conflict: it is said on a declaration not refused on its own (#175).
    |> validate_declarations(declarations)
    |> validate_one_declaration(given, declarations)
    |> validate_name(application, given, declarations)
    |> validate_length(:principals, min: 1)
    |> Strict.refuse_null(:principals)
    |> Strict.validate_each_format(:principals, @identifier, "is not a principal kind")
    |> Strict.if_field_valid(
      :principals,
      &Strict.validate_each_length(&1, :principals, "a kind", Strict.max_name())
    )
    |> Strict.validate_unique(:principals)
  end

  # The declarations a capability gives: a key the document gives a value, an empty or mistyped one
  # included, so that `"command": ""` beside a query is refused rather than dropped from the
  # canonical form. `null` is a field left out (docs/manifest.md).
  defp given(params, declarations),
    do: Enum.filter(declarations, &(Map.get(params, Atom.to_string(&1)) != nil))

  # v1 keeps its refusal: a capability without `command` is missing it. v2 names the three.
  defp validate_one_declaration(changeset, _given, [:command]),
    do: validate_required(changeset, :command)

  defp validate_one_declaration(changeset, given, _declarations) do
    case given do
      [one] ->
        validate_required(changeset, one)

      [] ->
        add_error(changeset, :command, "one of command, query or record is required")

      [_first | _more] ->
        add_error(
          changeset,
          conflict_field(changeset, given),
          "only one of command, query or record, not #{Enum.join(given, " and ")}"
        )
    end
  end

  # The conflict is said on the first declaration not already refused on its own, mistyped or
  # malformed, so that no field carries both reasons (#175). When every one is, it is said on the
  # first all the same: the conflict is a reason of its own, and there is no other field to say it.
  defp conflict_field(changeset, [first | _more] = given),
    do: Enum.find(given, first, &Strict.field_valid?(changeset, &1))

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
  # is checked only against a valid declaration, which the refusal then repeats, and only when the
  # capability gives one: beside another, the conflict is the reason, and a name is not checked
  # against a declaration that is itself refused (#175).
  defp validate_name(changeset, _application, [_first, _second | _more], _declarations),
    do: changeset

  defp validate_name(changeset, application, _given, declarations) do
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
