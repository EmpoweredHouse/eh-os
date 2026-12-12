defmodule Ehos.Mcp.Catalogue do
  @moduledoc """
  What the `mcp` role's tools read from a person's view (D-214): the capabilities and processes
  each application opens to assistants, cut by EHOS to what the person's credential would carry
  in the environment (`Ehos.SignIn.AssistantExchange`). Nothing here calls anything.

  A call's arguments are checked against the capability's input schema before the role sends it,
  within a bound on the work of the check: a schema is the application's, and one `pattern` can
  take far longer than a call should.
  """

  # The most entries `find` returns: the model asks again with more words for the rest.
  @max_found 50
  # What `find` shows of a description: its first line, up to so many characters.
  @max_line 200
  # The most reductions a schema check may use. A check of arguments as they come takes 2,000 to
  # 9,000, 40,000 values in 256 KiB about 2,000,000, and a `pattern` at PCRE's match limit about
  # 2,000,000 for each value, about 0.1 second. A bound on work, not on time, so that a check that
  # waits for a scheduler on a busy node is not refused (#2384).
  @check_reductions 25_000_000
  # How many milliseconds pass between two counts of the check's reductions.
  @check_tick 10
  # The values one query sends, lists counted by member: an argument object of 256 KiB holds far more.
  @max_pairs 1_000
  # D-214: the featured tools one person sees, so `tools/list` never returns more than 25.
  @max_featured 20
  # What an MCP client takes as a tool's name (phantom_mcp's `Phantom.Tool`).
  @tool_name ~r/\A[A-Za-z0-9_.-]{1,128}\z/
  # What the application's engine takes as an idempotency key (`EhosContract.Plug`).
  @idempotency_key ~r/\A[\x21-\x7E]{1,255}\z/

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
  its input schema within `reductions` of work; or the reason it cannot be sent, for the model.
  """
  @spec query(view(), String.t(), String.t(), map(), pos_integer()) ::
          {:ok, %{address: String.t(), capability: String.t(), pairs: [{String.t(), String.t()}]}}
          | {:error, String.t()}
  def query(view, application, capability, arguments, reductions \\ @check_reductions) do
    with {:ok, app, entry} <- capability(view, application, capability),
         :ok <- kind(entry, "query"),
         :ok <- check(entry["input"], arguments, reductions),
         {:ok, pairs} <- pairs(arguments) do
      {:ok, %{address: app["address"], capability: capability, pairs: pairs}}
    end
  end

  @doc """
  The command or recording `capability` of `application` in `view`, with its address, once
  `arguments` hold to its input schema within `reductions` of work and `key` is an idempotency
  key the engine takes: required for a command that creates its unit (D-214), sent whenever given.
  `confirm` says whether the person confirms it before it is sent.
  """
  @spec command(view(), String.t(), String.t(), map(), String.t() | nil, pos_integer()) ::
          {:ok,
           %{
             address: String.t(),
             application: String.t(),
             capability: String.t(),
             kind: :command | :record,
             label: String.t(),
             confirm: boolean(),
             input: map(),
             key: String.t() | nil
           }}
          | {:error, String.t()}
  def command(view, application, capability, arguments, key, reductions \\ @check_reductions) do
    with {:ok, app, entry} <- capability(view, application, capability),
         {:ok, kind} <- sent_kind(entry),
         :ok <- key(entry, key),
         :ok <- check(entry["input"], arguments, reductions) do
      {:ok,
       %{
         address: app["address"],
         application: app["application"],
         capability: capability,
         kind: kind,
         label: entry["label"],
         confirm: entry["confirm"] == true,
         input: arguments,
         key: key
       }}
    end
  end

  defp sent_kind(%{"kind" => "command"}), do: {:ok, :command}
  defp sent_kind(%{"kind" => "record"}), do: {:ok, :record}

  defp sent_kind(%{"capability" => capability, "kind" => kind}),
    do: {:error, "#{capability} is a #{kind}, not a command or a recording. Use query for it."}

  defp key(%{"creates" => true, "capability" => capability}, nil) do
    {:error,
     "#{capability} creates something, so it needs an idempotency_key. " <>
       "Make a key, and send the same key again if you send this command again."}
  end

  defp key(_entry, nil), do: :ok

  defp key(_entry, key) do
    if Regex.match?(@idempotency_key, key),
      do: :ok,
      else:
        {:error,
         "The idempotency_key is not correct. Send 1 to 255 printable ASCII characters, with no spaces."}
  end

  @doc """
  The featured capabilities in `view` (D-214), each a tool of its own named
  `<application>__<capability>`: at most #{@max_featured}, in the order of application and
  capability name. One whose name an MCP client cannot take is left to `find`.
  """
  @spec featured(view()) :: [
          %{name: String.t(), application: String.t(), capability: String.t(), entry: map()}
        ]
  def featured(view) do
    for application <- applications(view),
        entry <- application["document"]["capabilities"] || [],
        entry["exposure"] == "featured",
        name = "#{application["application"]}__#{entry["capability"]}",
        Regex.match?(@tool_name, name) do
      %{
        name: name,
        application: application["application"],
        capability: entry["capability"],
        entry: entry
      }
    end
    |> Enum.sort_by(&{&1.application, &1.capability})
    |> Enum.take(@max_featured)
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

  # The application's schema, checked in a process of its own that is killed past its bound.
  defp check(schema, arguments, reductions) do
    task = Task.async(fn -> validated(schema, arguments) end)
    awaited(task, reductions, Task.yield(task, @check_tick))
  end

  defp awaited(_task, _reductions, {:ok, result}), do: result

  defp awaited(task, reductions, nil) do
    case Process.info(task.pid, :reductions) do
      {:reductions, used} when used > reductions -> stopped(Task.shutdown(task, :brutal_kill))
      _running_or_done -> awaited(task, reductions, Task.yield(task, @check_tick))
    end
  end

  defp stopped({:ok, result}), do: result

  defp stopped(nil),
    do: {:error, "The arguments took too long to check against the capability's schema."}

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
