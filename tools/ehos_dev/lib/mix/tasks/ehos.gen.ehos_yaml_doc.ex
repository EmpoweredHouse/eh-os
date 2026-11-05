defmodule Mix.Tasks.Ehos.Gen.EhosYamlDoc do
  @shortdoc "Generates the table of ehos.yaml's fields from its JSON Schema"

  @moduledoc """
  Writes the table of each `ehos.yaml` version's fields into `docs/ehos-yaml.md`, from its JSON
  Schema in `priv/schemas/ehos.yaml/` (D-51).

      $ mix ehos.gen.ehos_yaml_doc          # writes the tables
      $ mix ehos.gen.ehos_yaml_doc --check  # fails if the page differs from the schemas

  `--page` writes or checks another copy of the page instead.

  The schema is the definition and the page is derived from it. `mix check` runs the `--check`
  form, so a table edited by hand, or left behind by a schema, fails CI. See `Ehos.Dev.EhosYamlDoc`.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos.Dev

  alias Ehos.Dev.EhosYamlDoc

  @impl Mix.Task
  def run(args) do
    {opts, _args} = OptionParser.parse!(args, strict: [check: :boolean, page: :string])
    page = Keyword.get(opts, :page, EhosYamlDoc.page())
    current = File.read!(page)

    case EhosYamlDoc.render(current) do
      {:ok, ^current} ->
        Mix.shell().info("#{page} is up to date")

      {:ok, rendered} ->
        if opts[:check] do
          Mix.raise(
            "#{page} differs from the schemas. Run `mix ehos.gen.ehos_yaml_doc` and commit it."
          )
        else
          File.write!(page, rendered)
          Mix.shell().info("wrote #{page}")
        end

      {:error, reason} ->
        Mix.raise("#{page} has #{reason}")
    end
  end
end
