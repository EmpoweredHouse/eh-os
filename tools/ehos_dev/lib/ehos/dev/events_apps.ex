defmodule Ehos.Dev.EventsApps do
  @moduledoc """
  The three applications of Stage 17's closing test (`test/cluster/events_closing_test.exs`,
  #2016), made from the template as a developer makes one, and built into images.

  `make/2` runs `ehosctl init`, the release eh-os pins (`Ehos.Dev.Ehosctl`), for each of
  `events_a`, `events_b` and `events_c` in a directory, changes their code (`changed/3`), writes
  each one's manifest with `mix ehos_contract.manifest`, builds its image from the generated
  `Dockerfile`, and saves it. In the directory it leaves, for each application, `<name>.tar`, the
  image `ehos-events/<name>:closing` as `docker save` writes it, and `<name>.manifest.json`.

  `ehosctl init` resolves the newest Phoenix project and its dependencies from Hex, with no lock,
  and compiles them, so their code runs where this runs. CI runs it in a job of its own that holds
  no token and reaches no cluster, and hands the images to the Cluster job's failover shard
  (`.github/workflows/ci.yml`, "Events applications").
  """

  alias EhosPlatform.CommandRunnerImpl

  @applications ["events-a", "events-b", "events-c"]
  @sightings "tools/ehos_dev/priv/events/sightings.ex.eex"

  # The template's publication of an entry, which the publisher's `changed/3` gives a business key.
  @recorded ~r/(publish\(?:entry_recorded,\s*from: :recorded,\s*fields: \[:entry_id, :amount\])/

  # What a generated project runs under: its own toolchain and Mix environment, not this one's,
  # and no token of the caller's.
  @cleared ~w(MIX_ENV MIX_TEST_PARTITION MIX_BUILD_PATH MIX_DEPS_PATH GITHUB_TOKEN GH_TOKEN
              MISE_GITHUB_TOKEN EHOSCTL_TEST_BINARY EHOSCTL_INSTALLATION)

  @doc "The applications' names in EHOS, the publisher's first."
  @spec applications() :: [String.t()]
  def applications, do: @applications

  @doc "The image `make/2` saves for `name`."
  @spec image(String.t()) :: String.t()
  def image(name), do: "ehos-events/#{name}:closing"

  @doc """
  Makes, builds and saves the three applications in `dir`, with the `ehosctl` binary `ehosctl`.

  Options: `:runner`, an `EhosPlatform.CommandRunner`.
  """
  @spec make(Path.t(), Path.t(), keyword()) :: :ok | {:error, String.t()}
  def make(dir, ehosctl, opts \\ []) do
    runner = Keyword.get(opts, :runner, CommandRunnerImpl)
    projects = Path.join(dir, "projects")
    File.mkdir_p!(projects)
    secret = Path.join(dir, "github_token")
    # The template's Dockerfile mounts a build secret, which public repositories do not need.
    File.write!(secret, "unused")

    Enum.reduce_while(@applications, :ok, fn name, :ok ->
      case made(runner, {dir, projects, secret, ehosctl}, name) do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  defp made(runner, {dir, projects, secret, ehosctl}, name) do
    otp = otp(name)
    project = Path.join(projects, otp)
    manifest = Path.join(dir, name <> ".manifest.json")

    with :ok <- step(runner, projects, "ehosctl init #{otp}", env([ehosctl, "init", otp])),
         :ok <- write_changed(project, name),
         :ok <-
           step(
             runner,
             project,
             "#{name}'s manifest",
             env(~w(mise exec -- mix ehos_contract.manifest --output) ++ [manifest])
           ),
         :ok <-
           step(runner, project, "#{name}'s image", [
             "docker",
             "build",
             "--tag",
             image(name),
             "--secret",
             "id=github_token,src=#{secret}",
             "."
           ]) do
      step(runner, dir, "#{name}'s saved image", [
        "docker",
        "save",
        "--output",
        Path.join(dir, name <> ".tar"),
        image(name)
      ])
    end
  end

  defp env(command),
    do: ["env" | Enum.flat_map(@cleared, &["-u", &1])] ++ ["EHOSCTL_NO_UPDATE_NOTICE=1" | command]

  defp step(runner, dir, what, [program | args]) do
    case runner.run_in(dir, program, args) do
      {_output, 0} -> :ok
      {:error, :not_found} -> {:error, "#{what}: `#{program}` is not installed"}
      {output, status} -> {:error, "#{what} failed with exit status #{status}:\n#{tail(output)}"}
    end
  end

  defp tail(output), do: output |> String.split("\n") |> Enum.take(-40) |> Enum.join("\n")

  defp write_changed(project, name) do
    with {:ok, path, source} <- changed(project, name, &File.read/1) do
      File.mkdir_p!(Path.dirname(path))
      File.write!(path, source)
    end
  end

  @doc """
  What `make/2` changes in the generated project `project` of `name`: a file's path and its new
  source, read with `read` where the change is to a file there.

  The publisher's `entry_recorded` publication gets `idempotent_on: [:entry_id]`, so a
  subscriber's inbox knows an entry published again under a new id (FM-08). Each subscriber gets
  a contract that subscribes to it and notes each entry it takes
  (`tools/ehos_dev/priv/events/sightings.ex.eex`).
  """
  @spec changed(Path.t(), String.t(), (Path.t() -> {:ok, String.t()} | {:error, term()})) ::
          {:ok, Path.t(), String.t()} | {:error, String.t()}
  def changed(project, "events-a", read) do
    path = Path.join(project, "lib/events_a/contracts/entries.ex")

    with {:ok, source} <- read_source(read, path),
         true <-
           Regex.match?(@recorded, source) ||
             {:error,
              "#{path} no longer publishes " <>
                ":entry_recorded with the fields the closing test expects"} do
      {:ok, path, Regex.replace(@recorded, source, "\\1,\n    idempotent_on: [:entry_id]")}
    end
  end

  def changed(project, name, _read) do
    otp = otp(name)

    source =
      EEx.eval_file(Ehos.Dev.path(@sightings), assigns: [module: Macro.camelize(otp), name: name])

    {:ok, Path.join(project, "lib/#{otp}/contracts/sightings.ex"), source}
  end

  defp read_source(read, path) do
    case read.(path) do
      {:ok, source} -> {:ok, source}
      {:error, reason} -> {:error, "#{path} could not be read: #{inspect(reason)}"}
    end
  end

  defp otp(name), do: String.replace(name, "-", "_")
end
