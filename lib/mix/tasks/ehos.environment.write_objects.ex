defmodule Mix.Tasks.Ehos.Environment.WriteObjects do
  @shortdoc "Writes the EhosEnvironment of every environment in the local governance database"

  @moduledoc """
  Writes the `EhosEnvironment` of every environment in the database of the console running from
  source, to the local cluster: for a database from before 0.3.0, whose environments have none.

      $ mix ehos.environment.write_objects

  It is `Ehos.Release.write_environment_objects/0`, the command a release runs as
  `bin/ehos eval 'Ehos.Release.write_environment_objects()'`, from Mix.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos

  @requirements ["app.config"]

  @impl Mix.Task
  def run([]), do: Ehos.Release.write_environment_objects()
  def run(_args), do: Mix.raise("usage: mix ehos.environment.write_objects")
end
