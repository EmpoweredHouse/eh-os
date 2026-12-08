defmodule Ehos.Queries do
  @moduledoc """
  The queries a process makes while a function runs, by the table each reads (Ecto's `source`), for
  a test that holds how often a page reads something: a LiveView's own queries, not those of the
  tests running beside it.
  """

  @doc "Runs `fun`, and returns its result with the sources of the queries `pid` made meanwhile."
  @spec made_by(pid(), (-> result)) :: {result, [String.t() | nil]} when result: var
  def made_by(pid, fun) do
    test = self()
    id = {__MODULE__, make_ref()}

    :ok =
      :telemetry.attach(
        id,
        [:ehos, :repo, :query],
        &__MODULE__.handle/4,
        {pid, test, id}
      )

    try do
      result = fun.()
      # Every query `pid` made before it answers this is in the mailbox once it has answered.
      _state = :sys.get_state(pid)
      {result, collect(id, [])}
    after
      :telemetry.detach(id)
    end
  end

  @doc """
  Runs `fun` in this process, and returns its result with the sources of the queries it made: for
  a test that holds how often a context's function reads something.
  """
  @spec made((-> result)) :: {result, [String.t() | nil]} when result: var
  def made(fun) do
    test = self()
    id = {__MODULE__, make_ref()}
    :ok = :telemetry.attach(id, [:ehos, :repo, :query], &__MODULE__.handle/4, {test, test, id})

    try do
      result = fun.()
      {result, collect(id, [])}
    after
      :telemetry.detach(id)
    end
  end

  @doc false
  def handle(_event, _measurements, metadata, {pid, test, id}) do
    if self() == pid, do: send(test, {id, metadata.source})
  end

  defp collect(id, sources) do
    receive do
      {^id, source} -> collect(id, [source | sources])
    after
      0 -> Enum.reverse(sources)
    end
  end
end
