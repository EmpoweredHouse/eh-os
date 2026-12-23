defmodule Ehos.Ei.PageCheck do
  @moduledoc """
  What the `ei` role does to the values of a page an application answered, for a page of rows
  (`Ehos.Ei.ViewPage`) and a page of documents (`Ehos.Ei.DocumentPage`) alike:

    * it builds a field's schema once for a read, with its `format`s (`Ehos.Ei.Formats`), and checks
      each value against it;
    * it puts a pseudonym (`Ehos.Ei.Pseudonyms`) in place of each leaf the schema marks
      `x-ehos-pseudonym`, at any depth, in a list or an object, in the domain of its marker:
      `ehos/person` for `ehos.person`, `<environment>/<application>/<marker>` for any other;
    * it runs the check of one page in a process of its own, killed past its limits, as
      `Ehos.Mcp.Catalogue` checks a capability's arguments, so one page cannot hold the replica.
  """

  alias Ehos.Ei.{Formats, Pseudonyms, ViewPage}

  @marker "x-ehos-pseudonym"
  @check_tick 10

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
  What `check` answers, run in a process of its own that is killed past either of `limits`
  (`Ehos.Ei.ViewPage.limits/0`); `{:error, :too_long}` when it was.
  """
  @spec bounded((-> result), ViewPage.limits()) :: result | {:error, :too_long}
        when result: term()
  def bounded(check, limits) do
    task = Task.async(check)

    bounds = %{
      reductions: Keyword.fetch!(limits, :reductions),
      deadline: System.monotonic_time(:millisecond) + Keyword.fetch!(limits, :milliseconds)
    }

    awaited(task, bounds, nil)
  end

  defp continued({:ok, item}, done), do: {:cont, {:ok, [item | done]}}
  defp continued(error, _done), do: {:halt, error}

  defp reversed({:ok, done}), do: {:ok, Enum.reverse(done)}
  defp reversed(error), do: error

  defp domain(_read, "ehos.person"), do: "ehos/person"
  defp domain(read, marker), do: "#{read.environment}/#{read.application}/#{marker}"

  defp awaited(_task, _bounds, {:ok, result}), do: result
  # Only a caller that traps exits sees this, for a task killed from outside: a page's check
  # answers every raise.
  defp awaited(_task, _bounds, {:exit, _reason}), do: {:error, :too_long}

  defp awaited(task, bounds, nil) do
    if past?(task, bounds),
      do: stopped(Task.shutdown(task, :brutal_kill)),
      else: awaited(task, bounds, Task.yield(task, @check_tick))
  end

  defp past?(task, %{reductions: reductions, deadline: deadline}) do
    System.monotonic_time(:millisecond) > deadline or
      used(Process.info(task.pid, :reductions)) > reductions
  end

  # A task that has ended has used nothing more: its result waits in the mailbox.
  defp used({:reductions, used}), do: used
  defp used(nil), do: 0

  defp stopped({:ok, result}), do: result
  defp stopped(_killed), do: {:error, :too_long}
end
