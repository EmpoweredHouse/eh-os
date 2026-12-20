defmodule Ehos.Dev.LicensingPlaces.Tracer do
  @moduledoc """
  A compiler tracer (`Code.put_compiler_option/2`'s `:tracers`) that records each call of a
  function of `Ehos.Licensing.Features` with no argument, remote or imported, by the module and
  function it is in and the file (D-247).

  The compiler runs a tracer in many processes, so it records into a public table that `start/0`
  makes, owned by the process that compiles; with no table, it records nothing. Only a forced
  compilation traces every module.
  """

  @table __MODULE__
  @features Ehos.Licensing.Features

  @typedoc "The function called, the module and the function it is called from, and the file."
  @type call :: {atom(), module(), {atom(), arity()} | nil, Path.t()}

  @doc "Makes the table the tracer records into, owned by the calling process. Empties one there."
  @spec start() :: :ok
  def start do
    if :ets.whereis(@table) == :undefined,
      do: @table = :ets.new(@table, [:named_table, :public, :set]),
      else: true = :ets.delete_all_objects(@table)

    :ok
  end

  @doc "What the tracer recorded since `start/0`."
  @spec records() :: [call()]
  def records, do: @table |> :ets.tab2list() |> Enum.map(fn {record} -> record end)

  @doc false
  @spec trace(tuple() | atom(), Macro.Env.t()) :: :ok
  def trace({kind, _meta, @features, name, 0}, env)
      when kind in [:remote_function, :imported_function] do
    if :ets.whereis(@table) != :undefined,
      do: true = :ets.insert(@table, {{name, env.module, env.function, env.file}})

    :ok
  end

  def trace(_event, _env), do: :ok
end
