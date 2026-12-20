defmodule Mix.Tasks.Ehos.Gen.LicensingPlaces do
  @shortdoc "Lists each place in the code that checks an Enterprise feature"

  @moduledoc """
  Compiles eh-os again with `--force` while `Ehos.Dev.LicensingPlaces.Tracer` records each call of
  a function of `Ehos.Licensing.Features`, and writes the list of places into `docs/licensing.md`
  (D-247).

      $ mix ehos.gen.licensing_places          # writes the list
      $ mix ehos.gen.licensing_places --check  # fails if the page differs from the code, or a
                                               # feature that is not retired has no place

  `--page` writes or checks another copy of the page instead.

  A forced compilation traces every module, so the list is never partial. `mix check` runs the
  `--check` form in a VM of its own, where no module of the project is loaded yet, so a check
  removed or moved to another function changes the page in the same diff. See
  `Ehos.Dev.LicensingPlaces`.
  """

  use Mix.Task
  use Boundary, classify_to: Ehos.Dev

  alias Ehos.Dev.LicensingPlaces

  @impl Mix.Task
  def run(args) do
    {opts, _args} = OptionParser.parse!(args, strict: [check: :boolean, page: :string])

    case LicensingPlaces.run(opts) do
      {:ok, message} -> Mix.shell().info(message)
      {:error, message} -> Mix.raise(message)
    end
  end
end
