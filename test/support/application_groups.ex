defmodule Ehos.ApplicationGroups do
  @moduledoc """
  Holds async tests to the groups of the rows that the tests share: the shared fixtures'
  applications (#771), and the AI assistants that `Ehos.SignIn.KnownAssistants` knows (#2388).

  Each test's rows stay uncommitted in its sandbox until it ends, so an async test that inserts a
  unique value another module's test holds waits for that test to end; many on one name queue past
  Postgrex's timeout, and two that insert two such values in opposite orders deadlock. The modules
  that insert one therefore run in its group, whose modules never run at the same time.

  `attach/0` watches every insert into `applications` and `assistant_clients`; `watch/1`, from the
  case templates' setup, marks the test's process, and fails the test once it ends if an async one
  inserted a shared application or a known assistant's address outside its group, from its own
  process or one it started (`$callers`: a LiveView's, a task's). A process given the sandbox with
  `Sandbox.allow/3` alone is not seen.
  """

  import ExUnit.Callbacks, only: [on_exit: 1]

  @applications %{"office" => :office_application, "ledger" => :ledger_application}
  @assistants Map.new(Ehos.SignIn.KnownAssistants.all(), &{&1.url, :known_assistants})
  @instead %{
    office_application: "rename the manifest",
    ledger_application: "rename the manifest",
    known_assistants: "list an address of its own (unique_url/1)"
  }
  @table __MODULE__

  @doc "Starts watching inserts into `applications` and `assistant_clients`, once, before the suite runs."
  def attach do
    _named = :ets.new(@table, [:public, :named_table, :duplicate_bag])

    :ok =
      :telemetry.attach(
        "#{inspect(__MODULE__)}",
        [:ehos, :repo, :query],
        &__MODULE__.handle/4,
        nil
      )
  end

  @doc "Marks the test whose `tags` these are, and fails it if it inserts outside its group."
  def watch(tags) do
    test = self()
    Process.put(__MODULE__, {tags[:async], tags[:test_group]})

    on_exit(fn ->
      case :ets.take(@table, test) do
        [] -> :ok
        inserted -> raise refusal(inserted)
      end
    end)
  end

  defp refusal([{_test, _name, group, _required} | _] = inserted) do
    names = inserted |> Enum.map(&elem(&1, 1)) |> Enum.uniq()
    required = inserted |> Enum.map(&elem(&1, 3)) |> Enum.uniq()

    "an async test inserted #{Enum.join(names, " and ")} in " <>
      if(group, do: "group: #{inspect(group)}", else: "no group") <>
      ", where only #{Enum.map_join(required, " or ", &"group: #{inspect(&1)}")}" <>
      " may: run its module in that group, or #{required |> Enum.map(&@instead[&1]) |> Enum.uniq() |> Enum.join(" or ")} " <>
      "(CONTRIBUTING.md, \"Tests\")"
  end

  @doc false
  def handle(
        _event,
        _measurements,
        %{query: ~s(INSERT INTO "applications") <> _, params: params},
        _
      ),
      do: inserted(Enum.find(params, &is_binary/1), @applications)

  def handle(
        _event,
        _measurements,
        %{query: ~s(INSERT INTO "assistant_clients") <> _, params: params},
        _
      ),
      do: inserted(Enum.find(params, &is_map_key(@assistants, &1)), @assistants)

  def handle(_event, _measurements, _metadata, _config), do: :ok

  defp inserted(name, groups) do
    with required when required != nil <- Map.get(groups, name),
         {test, {true, group}} when group != required <- marked() do
      :ets.insert(@table, {test, name, group, required})
    end

    :ok
  end

  # The test that made the insert: this process, or the first of its callers a test marked.
  defp marked do
    Enum.find_value([self() | List.wrap(Process.get(:"$callers"))], fn pid ->
      with {:dictionary, dictionary} <- Process.info(pid, :dictionary),
           {_key, mark} <- List.keyfind(dictionary, __MODULE__, 0),
           do: {pid, mark},
           else: (_none -> nil)
    end)
  end
end
