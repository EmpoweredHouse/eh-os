defmodule Ehos.Ei.PageCheck do
  @moduledoc """
  What the `ei` role does to the values of a page an application answered, for a page of rows
  (`Ehos.Ei.ViewPage`) and a page of documents (`Ehos.Ei.DocumentPage`) alike:

    * it builds a field's schema once for a read, with its `format`s (`Ehos.Ei.Formats`), and checks
      each value against it;
    * it puts a pseudonym (`Ehos.Ei.Pseudonyms`) in place of each leaf the schema marks
      `x-ehos-pseudonym`, at any depth, in a list or an object, in the domain of its marker:
      `ehos/person` for `ehos.person`, `<environment>/<application>/<marker>` for any other;
    * it says which fields of a page are not the view's, for the reason the page is withheld.
  """

  alias Ehos.Ei.{Formats, Pseudonyms, ViewPage}

  @marker "x-ehos-pseudonym"
  # A name of a field, as the export document's schema has it, and at most so many in a reason.
  @field_name ~r/\A[a-z][a-z0-9_]{0,254}\z/
  @max_names 5

  @doc "The schema `schema` of the field `name`, built to check values, or why it cannot be."
  @spec root(String.t(), map()) :: {:ok, JSV.Root.t()} | {:error, String.t()}
  def root(name, schema) do
    case schema |> Ehos.JsonSchema.ecma() |> JSV.build(formats: [Formats]) do
      {:ok, root} -> {:ok, root}
      {:error, _why} -> {:error, "the schema of field #{name} cannot be built"}
    end
  end

  @doc "Whether `value` is valid against `root`, a schema `root/2` built."
  @spec valid?(term(), JSV.Root.t()) :: boolean()
  def valid?(value, root), do: match?({:ok, _valid}, JSV.validate(value, root))

  @doc "Whether `part` can be a part of a key: a string, a number or a boolean."
  @spec part?(term()) :: boolean()
  def part?(part), do: is_binary(part) or is_number(part) or is_boolean(part)

  @doc "Each of `items` as `check` answers it, in order, or the first error it gives."
  @spec each([term()], (term() -> {:ok, term()} | {:error, term()})) ::
          {:ok, [term()]} | {:error, term()}
  def each(items, check) do
    items
    |> Enum.reduce_while({:ok, []}, fn item, {:ok, done} -> continued(check.(item), done) end)
    |> reversed()
  end

  @doc """
  What gives the pseudonym of an id under a marker for the recipient of `read`, in its generation,
  under the installation's pseudonym key.
  """
  @spec pseudonym(ViewPage.read()) :: (String.t(), String.t() | integer() -> String.t())
  def pseudonym(read) do
    key = Pseudonyms.key(read.master, read.recipient, read.generation)
    fn marker, id -> Pseudonyms.pseudonym(key, read.generation, domain(read, marker), id) end
  end

  @doc """
  `value` with each leaf that `schema` marks replaced by its pseudonym, as `pseudonym/1` gives it.
  Raises `ArgumentError` when a marked leaf holds no string and no integer: the check of a page
  answers it.
  """
  @spec hidden(term(), map(), (String.t(), String.t() | integer() -> String.t())) :: term()
  def hidden(nil, _schema, _pseudonym), do: nil

  def hidden(id, %{@marker => marker}, pseudonym) when is_binary(id) or is_integer(id),
    do: pseudonym.(marker, id)

  def hidden(_value, %{@marker => _marker}, _pseudonym),
    do: raise(ArgumentError, "a marked leaf holds no string and no integer")

  def hidden(list, %{"items" => %{} = items}, pseudonym) when is_list(list),
    do: Enum.map(list, &hidden(&1, items, pseudonym))

  def hidden(%{} = object, %{"properties" => %{} = members}, pseudonym) do
    Map.new(object, fn {name, value} ->
      {name, hidden(value, Map.get(members, name, %{}), pseudonym)}
    end)
  end

  def hidden(value, _schema, _pseudonym), do: value

  @doc """
  How many `fields` there are, what `which` says of them, and their names, for a reason: "2 fields of
  the view: day, shift". The names of an answer are the application's, and a reason is logged: a name
  can be any text, a person's address too, so only one that a field can have is given, and at most
  5 of them.
  """
  @spec fields([String.t(), ...], String.t()) :: String.t()
  def fields(fields, which) do
    names = fields |> Enum.filter(&(&1 =~ @field_name)) |> Enum.sort() |> Enum.take(@max_names)

    cond do
      names == [] -> "#{counted(fields)} #{which}"
      length(names) == length(fields) -> "#{counted(fields)} #{which}: #{Enum.join(names, ", ")}"
      true -> "#{counted(fields)} #{which}, among them #{Enum.join(names, ", ")}"
    end
  end

  defp counted([_field]), do: "1 field"
  defp counted(fields), do: "#{length(fields)} fields"

  defp continued({:ok, item}, done), do: {:cont, {:ok, [item | done]}}
  defp continued(error, _done), do: {:halt, error}

  defp reversed({:ok, done}), do: {:ok, Enum.reverse(done)}
  defp reversed(error), do: error

  defp domain(_read, "ehos.person"), do: "ehos/person"
  defp domain(read, marker), do: "#{read.environment}/#{read.application}/#{marker}"
end
