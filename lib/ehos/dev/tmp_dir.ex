defmodule Ehos.Dev.TmpDir do
  @moduledoc """
  A fresh temporary directory for the duration of a function, for EHOS's developer tooling.
  """

  @doc """
  Creates an empty directory under the system's temporary directory, named after `prefix`, calls
  `fun` with its path, and deletes it afterwards, also when `fun` raises. Returns what `fun`
  returns.
  """
  # The path is built from the system's temporary directory and a unique number, never from
  # input; this runs only in `mix ehos.*` tasks.
  # sobelow_skip ["Traversal.FileModule"]
  @spec with_tmp_dir(String.t(), (Path.t() -> result)) :: result when result: term()
  def with_tmp_dir(prefix, fun) do
    dir = Path.join(System.tmp_dir!(), "#{prefix}-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)

    try do
      fun.(dir)
    after
      File.rm_rf!(dir)
    end
  end
end
