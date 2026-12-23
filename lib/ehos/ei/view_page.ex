defmodule Ehos.Ei.ViewPage do
  @moduledoc """
  What the `ei` role makes of a page of rows that an application's export query answered, for one
  read the governance plane allowed: it checks the page against the read and against the view's
  entry in the export document, and puts a pseudonym in place of every marked leaf. A page that
  fails one check is withheld whole, so a recipient gets no part of it.

    * **The read.** The page has the view's format in force. A first page of a read by changes
      has a `read_at`, or the application could not say what changed (`:unknown_since`); a later
      page has the first page's `read_at`, `null` included. A page of a read by changes has
      `removed`, and a page of a whole read has no removed key.
    * **The fields.** The fields the governance plane could not read (`dropped`) are deleted from
      each row; the row then has exactly the view's fields. Its key is its key fields' values, and
      each removed key has one part for each key field.
    * **The values.** Each value, and each part of a removed key, is valid against its field's
      schema in the entry. The check runs in a process of its own, killed past its limits
      (`limits/0`), so one page cannot hold the replica (`Ehos.Ei.PageCheck`).
    * **The pseudonyms.** A leaf the entry marks `x-ehos-pseudonym` is replaced by its pseudonym
      (`Ehos.Ei.PageCheck`). A row's key is then made from its pseudonymised values, so a removed
      key is, byte for byte, the key its row had.
  """

  alias Ehos.Ei.PageCheck

  @marker "x-ehos-pseudonym"
  @max_instant 64
  @check_reductions 200_000_000
  @check_milliseconds 5_000

  @typedoc "A view's entry, built once for a read (`entry/3`)."
  @type entry :: %{
          key: [String.t()],
          fields: %{String.t() => %{schema: map(), root: JSV.Root.t()}},
          dropped: [String.t()],
          format: String.t()
        }

  @typedoc """
  The read a page belongs to: whether it is its first page and whether it reads by changes, the
  first page's `read_at` on a later page, where it reads, and the recipient's pseudonyms: its id,
  its generation and the installation's pseudonym key.
  """
  @type read :: %{
          first: boolean(),
          changes: boolean(),
          read_at: String.t() | nil,
          environment: String.t(),
          application: String.t(),
          recipient: String.t(),
          generation: pos_integer(),
          master: binary()
        }

  @typedoc "A page as the role answers it, before its `next` is sealed."
  @type t :: %{
          rows: [map()],
          removed: [list()],
          read_at: String.t() | nil,
          next: String.t() | nil
        }

  @typedoc """
  Why a page is withheld: the application cannot say what changed since the date
  (`:unknown_since`), its format is not the one in force (`:format_changed`), its check took
  longer than its limits (`:too_long`), or the page breaks a check, with which one.
  """
  @type refusal :: :unknown_since | :format_changed | :too_long | {:invalid_value, String.t()}

  @typedoc "How long the check of one page may take: `milliseconds:` and `reductions:`."
  @type limits :: [milliseconds: pos_integer(), reductions: pos_integer()]

  @doc """
  The limits of the check of one page: #{@check_milliseconds} ms and #{@check_reductions}
  reductions, about 5 times what the costliest page an application sends takes, 1 MiB of short
  identifiers that each become a pseudonym (measured: 800 KB of them take 10 to 30 million
  reductions and 0.6 seconds). A page of 1,000 rows of 7 fields takes about 40 ms.
  """
  @spec limits() :: limits()
  def limits, do: [milliseconds: @check_milliseconds, reductions: @check_reductions]

  @doc """
  The entry of a view as the governance plane gave it, `view` an object of the export document,
  with `dropped`, the fields it pruned, and `format`, the view's format in force; or why the role
  cannot read with it: a field without a schema, a schema JSV cannot build, a key field that is no
  field, or a marker under a keyword the pseudonyms do not reach.
  """
  @spec entry(map(), [String.t()], String.t()) :: {:ok, entry()} | {:error, String.t()}
  def entry(%{"key" => [_ | _] = key, "fields" => [_ | _] = fields}, dropped, format) do
    with {:ok, built} <- fields(fields),
         :ok <- keyed(key, built) do
      {:ok, %{key: key, fields: built, dropped: dropped, format: format}}
    end
  end

  def entry(_view, _dropped, _format), do: {:error, "the view has no key or no fields"}

  @doc """
  The page `answer`, the application's answer of status 200, for `read` of the view of `entry`,
  checked within `limits` and pseudonymised; or why it is withheld.
  """
  @spec page(entry(), read(), term(), limits()) :: {:ok, t()} | {:error, refusal()}
  def page(entry, read, %{"format" => format, "rows" => rows, "next" => next} = answer, limits)
      when is_binary(format) and is_list(rows) and (is_binary(next) or is_nil(next)) do
    with :ok <- in_force(format, entry.format),
         {:ok, read_at} <- read_at(read, Map.get(answer, "read_at")),
         {:ok, removed} <- removed(read, Map.fetch(answer, "removed")),
         {:ok, rows, removed} <-
           PageCheck.bounded(fn -> checked(entry, read, rows, removed) end, limits) do
      {:ok, %{rows: rows, removed: removed, read_at: read_at, next: next}}
    end
  end

  def page(_entry, _read, _answer, _limits),
    do: invalid("the answer is not a page of rows with a format and a next")

  defp fields(fields) do
    built = Enum.map(fields, &field/1)

    case Enum.find(built, &match?({:error, _why}, &1)) do
      nil -> {:ok, Map.new(built, fn {:ok, name, field} -> {name, field} end)}
      error -> error
    end
  end

  defp field(%{"name" => name, "schema" => %{} = schema}) when is_binary(name) do
    with :ok <- reached(name, schema),
         {:ok, root} <- PageCheck.root(name, schema) do
      {:ok, name, %{schema: schema, root: root}}
    end
  end

  defp field(_field), do: {:error, "a field has no name or no schema"}

  # Every marker must sit where `hidden/3` looks for it, under `properties` and `items` alone: a
  # marker it did not reach would let an identifier leave as it is.
  defp reached(name, schema) do
    if reachable(schema) == anywhere(schema),
      do: :ok,
      else: {:error, "the schema of field #{name} has a marker that is not on a leaf"}
  end

  defp reachable(%{} = schema) do
    own = if Map.has_key?(schema, @marker), do: 1, else: 0
    own + reachable_items(schema["items"]) + reachable_members(schema["properties"])
  end

  defp reachable_items(%{} = items), do: reachable(items)
  defp reachable_items(_none), do: 0

  defp reachable_members(%{} = members), do: Enum.sum_by(Map.values(members), &reachable/1)
  defp reachable_members(_none), do: 0

  defp anywhere(%{} = map) do
    own = if Map.has_key?(map, @marker), do: 1, else: 0
    own + Enum.sum_by(Map.values(map), &anywhere/1)
  end

  defp anywhere(list) when is_list(list), do: Enum.sum_by(list, &anywhere/1)
  defp anywhere(_value), do: 0

  defp keyed(key, fields) do
    case Enum.reject(key, &(is_binary(&1) and Map.has_key?(fields, &1))) do
      [] -> :ok
      missing -> {:error, "the key names #{inspect(missing)}, which are not fields of the view"}
    end
  end

  defp in_force(format, format), do: :ok
  defp in_force(_other, _in_force), do: {:error, :format_changed}

  # A read by changes whose first page has no date is not one: an engine from before the record
  # of changes ignores `since` and answers the whole view, which the reader must not take for the
  # changes.
  defp read_at(%{first: true, changes: true}, nil), do: {:error, :unknown_since}
  defp read_at(%{first: true}, nil), do: {:ok, nil}
  defp read_at(%{first: true}, at) when is_binary(at), do: instant(at)
  defp read_at(%{first: false, read_at: same}, same), do: {:ok, same}

  defp read_at(%{first: false}, _other),
    do: invalid("a later page has another read_at than the first page")

  defp read_at(_read, _other), do: invalid("read_at is not a date")

  defp instant(at) do
    if byte_size(at) <= @max_instant and match?({:ok, _at, _offset}, DateTime.from_iso8601(at)),
      do: {:ok, at},
      else: invalid("read_at is not an RFC 3339 instant")
  end

  # An empty `removed` written for one the application left out would lose its deletions.
  defp removed(%{changes: true}, {:ok, keys}) when is_list(keys), do: {:ok, keys}
  defp removed(%{changes: true}, _none), do: invalid("a page of a read by changes has no removed")
  defp removed(%{changes: false}, {:ok, []}), do: {:ok, []}
  defp removed(%{changes: false}, {:ok, nil}), do: {:ok, []}
  defp removed(%{changes: false}, :error), do: {:ok, []}
  defp removed(%{changes: false}, _keys), do: invalid("a page of a whole read has removed keys")

  # Runs in the task `Ehos.Ei.PageCheck.bounded/2` starts, so it answers every raise: an
  # identifier the pseudonyms cannot take raises in `Ehos.Ei.PageCheck.hidden/3`.
  defp checked(entry, read, rows, removed) do
    pseudonym = PageCheck.pseudonym(read)

    with {:ok, rows} <- PageCheck.each(rows, &row(entry, pseudonym, &1)),
         {:ok, removed} <-
           PageCheck.each(removed, &key(entry, pseudonym, &1, "a removed key")) do
      {:ok, rows, removed}
    end
  rescue
    error -> invalid("the page could not be checked (#{inspect(error.__struct__)})")
  end

  defp row(entry, pseudonym, %{"key" => key, "values" => %{} = values}) when is_list(key) do
    values = Map.drop(values, entry.dropped)

    with :ok <- same_fields(entry, values),
         :ok <- same_key(entry, key, values),
         :ok <- valid(entry, values) do
      hidden =
        Map.new(values, fn {name, value} ->
          {name, PageCheck.hidden(value, entry.fields[name].schema, pseudonym)}
        end)

      key = Enum.map(entry.key, &hidden[&1])

      if Enum.all?(key, &PageCheck.part?/1),
        do: {:ok, %{key: key, values: hidden}},
        else: not_a_part()
    end
  end

  defp row(_entry, _pseudonym, _row), do: invalid("a row is not a key and its values")

  @doc """
  `key`, a key of a row of `entry`'s view as the application sent it apart from the row, checked
  and pseudonymised with `pseudonym` (`Ehos.Ei.PageCheck.pseudonym/1`): one part for each key
  field, each valid against its field's schema, then a string, a number or a boolean. `noun` names
  the key in the reason it is refused for, such as `"a removed key"`. Raises as
  `Ehos.Ei.PageCheck.hidden/3` does.
  """
  @spec key(entry(), (String.t(), String.t() | integer() -> String.t()), term(), String.t()) ::
          {:ok, list()} | {:error, {:invalid_value, String.t()}}
  def key(entry, pseudonym, key, noun) when is_list(key) do
    pairs = Enum.zip(entry.key, key)

    with :ok <- one_part_each(entry, key, noun),
         :ok <- valid(entry, pairs) do
      key =
        Enum.map(pairs, fn {name, part} ->
          PageCheck.hidden(part, entry.fields[name].schema, pseudonym)
        end)

      if Enum.all?(key, &PageCheck.part?/1), do: {:ok, key}, else: not_a_part()
    end
  end

  def key(_entry, _pseudonym, _key, noun), do: invalid("#{noun} is not a list")

  defp one_part_each(entry, key, noun) do
    if length(key) == length(entry.key),
      do: :ok,
      else: invalid("#{noun} does not have one part for each key field")
  end

  defp same_fields(entry, values) do
    case {Map.keys(values) -- Map.keys(entry.fields), Map.keys(entry.fields) -- Map.keys(values)} do
      {[], []} ->
        :ok

      {[], missing} ->
        invalid("a row has no field #{Enum.join(Enum.sort(missing), ", ")}")

      {extra, _missing} ->
        invalid(
          "a row has the fields #{Enum.join(Enum.sort(extra), ", ")}, which the view does not export"
        )
    end
  end

  defp same_key(entry, key, values) do
    if key == Enum.map(entry.key, &values[&1]),
      do: :ok,
      else: invalid("a row's key is not the values of its key fields")
  end

  defp valid(entry, values) do
    case Enum.find(values, fn {name, value} ->
           not PageCheck.valid?(value, entry.fields[name].root)
         end) do
      nil -> :ok
      {name, _value} -> invalid("a value of the field #{name} is not valid against its schema")
    end
  end

  defp not_a_part, do: invalid("a part of a key is not a string, a number or a boolean")

  defp invalid(why), do: {:error, {:invalid_value, why}}
end
