defmodule Mix.Tasks.Ehos.Environment.Create do
  @shortdoc "Creates an environment in the local governance database"

  @moduledoc """
  Creates an environment in the database of the console running from source.

      $ mix ehos.environment.create production --type production
      $ mix ehos.environment.create review-42 --type ephemeral

  It is `Ehos.Release.create_environment/2`, the command a release runs as
  `bin/ehos eval 'Ehos.Release.create_environment("production", "production")'`, from Mix.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos

  @requirements ["app.config"]

  @usage "usage: mix ehos.environment.create NAME --type production|ephemeral"

  @impl Mix.Task
  def run(args) do
    case OptionParser.parse(args, strict: [type: :string]) do
      {[type: type], [name], []} -> Ehos.Release.create_environment(name, type)
      _ -> Mix.raise(@usage)
    end
  end
end
