defmodule Ehos.Reductions do
  @moduledoc """
  How much work a call takes, for a test that holds a crafted document to a bound: counted in
  reductions, which are the same on a busy machine, where the time of one call varied from 22 ms to
  1.6 s in CI (#2788).
  """

  use Boundary, top_level?: true, deps: []

  @doc """
  Runs `fun` in the caller's process, and answers the reductions it took there with what it
  returned. The work of another process, as one that `fun` starts, is not counted.
  """
  @spec counted((-> result)) :: {non_neg_integer(), result} when result: var
  def counted(fun) do
    {:reductions, before} = Process.info(self(), :reductions)
    result = fun.()
    {:reductions, later} = Process.info(self(), :reductions)
    {later - before, result}
  end
end
