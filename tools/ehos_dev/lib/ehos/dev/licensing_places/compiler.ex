defmodule Ehos.Dev.LicensingPlaces.Compiler do
  @moduledoc """
  Compiles eh-os while `Ehos.Dev.LicensingPlaces.Tracer` records, as a way out:
  `Ehos.Dev.LicensingPlaces.run/1` takes it in its options, defaulting to
  `Ehos.Dev.LicensingPlaces.CompilerImpl`; a test gives `Ehos.Dev.LicensingPlaces.CompilerMock`
  and says what was recorded (D-160).
  """

  @doc "Compiles every module of the project with the tracer, and answers what it recorded."
  @callback traced() :: [Ehos.Dev.LicensingPlaces.Tracer.call()]
end

defmodule Ehos.Dev.LicensingPlaces.CompilerImpl do
  @moduledoc """
  The project's compilers, run with `--force` and the tracer added, again if this VM ran them
  already. A VM that loaded the project's modules warns as it compiles them again, so `mix check`
  runs the task in a VM of its own.
  """

  @behaviour Ehos.Dev.LicensingPlaces.Compiler

  alias Ehos.Dev.LicensingPlaces.Tracer

  @impl true
  def traced do
    :ok = Tracer.start()
    compilers = Enum.map(Mix.Project.config()[:compilers], &"compile.#{&1}")
    Enum.each(["compile", "compile.all" | compilers], &Mix.Task.reenable/1)
    Mix.Task.run("compile", ["--force", "--tracer", inspect(Tracer)])
    Tracer.records()
  end
end
