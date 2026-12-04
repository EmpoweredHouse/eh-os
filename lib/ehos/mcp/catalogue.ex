defmodule Ehos.Mcp.Catalogue do
  @moduledoc """
  What the `mcp` role's tools read from a person's view (D-214): the capabilities and processes
  each application opens to assistants, cut by EHOS to what the person's credential would carry
  in the environment (`Ehos.SignIn.AssistantExchange`). Nothing here calls anything.

  A query's arguments are checked against the capability's input schema before the role sends
  it, within a second: a schema is the application's, and one `pattern` can
  take far longer than a call should.
  """

  # The most entries `find` returns: the model asks again with more words for the rest.
  @max_found 50
  # What `find` shows of a description: its first line, up to so many characters.
  @max_line 200
  @check_timeout 1_000
  # The values one query sends, lists counted by member: an argument object of 1 MiB holds far more.
  @max_pairs 1_000

  @typedoc "A person's view, as `c:Ehos.Mcp.Governance.view/2` answers it."
  @type view :: %{String.t() => term()}

  @doc """
  The capabilities and processes in `view` whose name, label or description holds `text`, in any
  case, or all of them for no text: at most `#{@max_found}`, with how many there were.
  """
  @spec find(view(), String.t() | nil) :: %{String.t() => term()}
  def find(view, text) do
    words = text |> to_string() |> String.downcase() |> String.split(~r/\s+/, trim: true)

    found =
      for application <- applications(view),
          entry <- entries(application),
          Enum.all?(words, &String.contains?(searched(entry), &1)),
          do: found(application, entry)

    %{"found" => Enum.take(found, @max_found), "total" => length(found)}
  end

  @doc "The capability `capability` of `application` in `view`, as the model needs it to call it."
  @spec describe(view(), String.t(), String.t()) :: {:ok, map()} | {:error, String.t()}
  def describe(view, application, capability) do
    with {:ok, app, entry} <- capability(view, application, capability) do
      {:ok,
       entry
       |> Map.take(~w[capability kind label description guidance confirm input output])
       |> Map.put("application", app["application"])}
    end
  end

  @doc "The process or the contract `id` of `application` in `view`, for its process owner."
  @spec explain(view(), String.t(), String.t()) :: {:ok, map()} | {:error, String.t()}
  def explain(view, application, id) do
    with {:ok, app} <- application(view, application) do
      document = app["document"]
      explained(app, id, find_by(document["processes"], id), find_by(document["contracts"], id))
    end
  end

  defp explained(app, _id, %{} = process, _contract),
    do: {:ok, Map.merge(process, %{"application" => app["application"], "kind" => "process"})}

  defp explained(app, _id, nil, %{} = contract), do: {:ok, contract(app, contract)}

  defp explained(app, id, nil, nil) do
    {:error,
     "#{app["application"]} has no process or contract #{id} open to you. Use find to see what it opens."}
  end

  @doc """
  The query `capability` of `application` in `view`, with its address, once `arguments` hold to
  its input schema within `timeout` milliseconds; or the reason it cannot be sent, for the model.
  """
  @spec query(view(), String.t(), String.t(), map(), pos_integer()) ::
          {:ok, %{address: String.t(), capability: String.t(), pairs: [{String.t(), String.t()}]}}
          | {:error, String.t()}
  def query(view, application, capability, arguments, timeout \\ @check_timeout) do
    with {:ok, app, entry} <- capability(view, application, capability),
         :ok <- kind(entry, "query"),
         :ok <- check(entry["input"], arguments, timeout),
         {:ok, pairs} <- pairs(arguments) do
      {:ok, %{address: app["address"], capability: capability, pairs: pairs}}
    end
  end

  defp applications(view), do: Map.get(view, "applications", [])

  defp entries(application) do
    document = application["document"]

    Enum.map(document["capabilities"], &Map.put(&1, "type", "capability")) ++
      Enum.map(document["processes"], &Map.put(&1, "type", "process"))
  end

  defp searched(entry) do
    [entry["capability"], entry["id"], entry["name"], entry["label"], entry["description"]]
    |> Enum.filter(&is_binary/1)
    |> Enum.join(" ")
    |> String.downcase()
  end

  defp found(application, %{"type" => "capability"} = entry) do
    %{
      "application" => application["application"],
      "capability" => entry["capability"],
      "kind" => entry["kind"],
      "label" => entry["label"],
      "description" => line(entry["description"])
    }
  end

  defp found(application, %{"type" => "process"} = entry) do
    %{
      "application" => application["application"],
      "process" => entry["id"],
      "label" => entry["label"],
      "description" => line(entry["description"])
    }
  end

  defp line(text) when is_binary(text),
    do: text |> String.split("\n", parts: 2) |> hd() |> String.slice(0, @max_line)

  defp line(_none), do: nil

  defp application(view, name) do
    case Enum.find(applications(view), &(&1["application"] == name)) do
      nil -> {:error, "No application #{name} is open to you here. Use find to see what is."}
      application -> {:ok, application}
    end
  end

  defp capability(view, application, capability) do
    with {:ok, app} <- application(view, application),
         do:
           entry(
             app,
             capability,
             find_by(app["document"]["capabilities"], capability, "capability")
           )
  end

  defp entry(app, capability, nil) do
    {:error,
     "#{app["application"]} has no capability #{capability} open to you. Use find to see what it opens."}
  end

  defp entry(app, _capability, entry), do: {:ok, app, entry}

  defp find_by(entries, value, key \\ "id"), do: Enum.find(entries || [], &(&1[key] == value))

  defp contract(app, contract) do
    capabilities =
      for entry <- app["document"]["capabilities"],
          entry["contract"] == contract["id"],
          do: entry["capability"]

    Map.merge(contract, %{
      "application" => app["application"],
      "kind" => "contract",
      "capabilities" => capabilities
    })
  end

  defp kind(%{"kind" => kind}, kind), do: :ok

  defp kind(%{"capability" => capability, "kind" => kind}, wanted),
    do: {:error, "#{capability} is a #{kind}, not a #{wanted}."}

  # The application's schema, checked in a process of its own that is killed at the time limit.
  defp check(schema, arguments, timeout) do
    task = Task.async(fn -> validated(schema, arguments) end)

    case Task.yield(task, timeout) || Task.shutdown(task, :brutal_kill) do
      {:ok, result} -> result
      _late -> {:error, "The arguments took too long to check against the capability's schema."}
    end
  end

  defp validated(schema, arguments) do
    root = schema |> Ehos.JsonSchema.ecma() |> JSV.build!()

    case JSV.validate(arguments, root) do
      {:ok, _valid} ->
        :ok

      {:error, error} ->
        {:error,
         "The arguments do not hold to the capability's input schema: " <>
           (error |> JSV.normalize_error() |> Jason.encode!() |> String.slice(0, 2_000))}
    end
  rescue
    _unusable -> {:error, "The capability's input schema cannot be read."}
  catch
    # A throw or an exit would end the request too: the task is linked to it.
    _kind, _reason -> {:error, "The capability's input schema cannot be read."}
  end

  # The application reads a query's arguments from its query string, a list as its member
  # repeated (`EhosContract.Plug`).
  defp pairs(arguments) do
    arguments
    |> Enum.reduce_while({:ok, [], 0}, fn {name, value}, {:ok, pairs, count} ->
      paired(name, values(value), pairs, count)
    end)
    |> limited()
  end

  defp paired(name, {:ok, values}, pairs, count) do
    count = count + length(values)

    if count > @max_pairs,
      do: {:halt, :too_many},
      else: {:cont, {:ok, Enum.reverse(Enum.map(values, &{name, &1}), pairs), count}}
  end

  defp paired(name, :error, _pairs, _count) do
    {:halt,
     {:error, "The argument #{name} is not a text, a number, a yes or no, or a list of them."}}
  end

  defp limited({:ok, pairs, _count}), do: {:ok, Enum.reverse(pairs)}

  defp limited(:too_many),
    do: {:error, "A query takes at most #{@max_pairs} values in its arguments."}

  defp limited({:error, _message} = error), do: error

  defp values(nil), do: {:ok, []}
  defp values(value) when is_binary(value), do: {:ok, [value]}
  defp values(value) when is_number(value) or is_boolean(value), do: {:ok, [to_string(value)]}

  defp values(list) when is_list(list) do
    if Enum.all?(list, &(is_binary(&1) or is_number(&1) or is_boolean(&1))),
      do: {:ok, Enum.map(list, &to_string/1)},
      else: :error
  end

  defp values(_other), do: :error
end
