defmodule Mix.Tasks.Ehos.Resources.Register do
  @shortdoc "Registers the data resources of config/dev.exs in the local governance database"

  @moduledoc """
  Registers the data resources the local cluster's chart installs in the database of the console
  running from source, as `bin/migrate` does in the cluster (D-54).

      $ mix ehos.resources.register

  It is `Ehos.Release.register_resources/0`, from Mix, with the list in `config/dev.exs`.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos

  @requirements ["app.start"]

  @impl Mix.Task
  def run([]), do: Ehos.Release.register_resources()
  def run(_args), do: Mix.raise("usage: mix ehos.resources.register")
end
