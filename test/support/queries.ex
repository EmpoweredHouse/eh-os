defmodule Ehos.Queries do
  @moduledoc """
  The queries a process makes while a function runs, by the table each reads (Ecto's `source`), for
  a test that holds how often a page reads something: a LiveView's own queries, not those of the
  tests running beside it.
  """

  @doc "Runs `fun`, and returns its result with the sources of the queries `pid` made meanwhile."
  @spec made_by(pid(), (-> result)) :: {result, [String.t() | nil]} when result: var
  def made_by(pid, fun) do
    {result, answered} = answered_by(pid, fun)
    {result, Enum.map(answered, fn {source, _rows} -> source end)}
  end

  @doc """
  Runs `fun`, and returns its result with the queries `pid` made meanwhile, each as its source and
  the number of rows it answered (`nil` for a query that failed).
  """
  @spec answered_by(pid(), (-> result)) ::
          {result, [{String.t() | nil, non_neg_integer() | nil}]}
        when result: var
  def answered_by(pid, fun) do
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
  Runs `fun`, which mounts a LiveView as `Phoenix.LiveViewTest.live/2` does, and returns its result
  with the sources of the queries the LiveView's process made, its mount's among them.
  """
  @spec mounted((-> {:ok, %{pid: pid()}, String.t()})) ::
          {{:ok, %{pid: pid()}, String.t()}, [String.t() | nil]}
  def mounted(fun) do
    test = self()
    id = {__MODULE__, make_ref()}
    :ok = :telemetry.attach(id, [:ehos, :repo, :query], &__MODULE__.handle/4, {:any, test, id})

    try do
      {:ok, view, _html} = result = fun.()
      _state = :sys.get_state(view.pid)
      {result, for({pid, {source, _rows}} <- collect(id, []), pid == view.pid, do: source)}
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
      {result, id |> collect([]) |> Enum.map(fn {source, _rows} -> source end)}
    after
      :telemetry.detach(id)
    end
  end

  @doc false
  def handle(_event, _measurements, metadata, {:any, test, id}),
    do: send(test, {id, {self(), {metadata.source, rows(metadata.result)}}})

  def handle(_event, _measurements, metadata, {pid, test, id}) do
    if self() == pid, do: send(test, {id, {metadata.source, rows(metadata.result)}})
  end

  defp rows({:ok, %{num_rows: rows}}), do: rows
  defp rows(_error), do: nil

  defp collect(id, queries) do
    receive do
      {^id, query} -> collect(id, [query | queries])
    after
      0 -> Enum.reverse(queries)
    end
  end
end
