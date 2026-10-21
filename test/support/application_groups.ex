defmodule Ehos.ApplicationGroups do
  @moduledoc """
  Holds async tests to the groups of the shared fixtures' applications (#771).

  Each test's rows stay uncommitted in its sandbox until it ends, so an async test that inserts an
  application another module's test holds waits for that test to end; many on one name queue past
  Postgrex's timeout, and their statements are cancelled. The modules that insert a shared
  fixture's application therefore run in its group, whose modules never run at the same time.

  `attach/0` watches every insert into `applications`; `watch/1`, from the case templates' setup,
  marks the test's process, and fails the test once it ends if an async one inserted a shared
  fixture's application outside that application's group, by whatever path, a LiveView's process
  included.
  """

  import ExUnit.Callbacks, only: [on_exit: 1]

  @groups %{"office" => :office_application, "ledger" => :ledger_application}
  @table __MODULE__

  @doc "Starts watching inserts into `applications`, once, before the suite runs."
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
        [] ->
          :ok

        [{_test, name, group} | _] ->
          raise "an async test inserted the application #{name} outside " <>
                  "group: #{inspect(@groups[name])}, in #{inspect(group)}: run its module in " <>
                  "that group, or rename the manifest (CONTRIBUTING.md, #771)"
      end
    end)
  end

  @doc false
  def handle(
        _event,
        _measurements,
        %{query: ~s(INSERT INTO "applications") <> _, params: params},
        _
      ) do
    with name when is_map_key(@groups, name) <- Enum.find(params, &is_binary/1),
         {test, {true, group}} when group != :erlang.map_get(name, @groups) <- marked() do
      :ets.insert(@table, {test, name, group})
    end

    :ok
  end

  def handle(_event, _measurements, _metadata, _config), do: :ok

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
