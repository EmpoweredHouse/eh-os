defmodule Ehos.Dev.EventsApps do
  @moduledoc """
  The three applications of the closing test of events between applications
  (`test/cluster/events_closing_test.exs`), made from the template as a developer makes one, and
  built into images. The test of the MCP server (`test/cluster/mcp_test.exs`) reads the
  publisher's query.

  `make/4` makes each of `events-a`, `events-b` and `events-c` with `ehosctl init`, the release
  eh-os pins (`Ehos.Dev.Ehosctl`), changes its code (`changed/3`), writes its manifest with
  `mix ehos_contract.manifest` and its assistant document with `mix ehos_contract.assistant`, and
  builds its image from the generated `Dockerfile`. It leaves in a directory `<name>.manifest.json`
  and `<name>.assistant.json` for each, and `events-apps.tar`, the three images
  `ehos-events/<name>:closing` as `docker save` writes them.

  `ehosctl init` resolves the newest Phoenix project and its dependencies from Hex, with no lock,
  and runs their code, and so does every step that compiles the project. Each such step runs inside
  a Docker build (`tools/ehos_dev/priv/events/`), which reaches neither this machine nor what runs
  here, and hands back only files, through `--output type=local`. What runs on this machine reads
  and writes those files and calls Docker. CI runs it in a job of its own, "Events applications"
  (`.github/workflows/cluster.yml`).
  """

  alias EhosPlatform.CommandRunnerImpl

  @applications ["events-a", "events-b", "events-c"]
  @events "tools/ehos_dev/priv/events"
  # Each subscriber's contract, and the modules that implement its aggregate and its policy:
  # without them the inbox raises on every message and NATS delivers it again.
  @subscriber [
    {"contracts/sightings.ex", "sightings.ex.eex"},
    {"sightings/sighting.ex", "sighting.ex.eex"},
    {"sightings/note_seen_entries.ex", "note_seen_entries.ex.eex"}
  ]
  # The publisher's read model and query, which the Cluster test of the MCP server asks
  # (`test/cluster/mcp_test.exs`): the template's contract has none. Its featured command is
  # written into the contract with the read model's declaration.
  @reader [
    {"lib/events_a/entries/entry_amounts.ex", "entry_amounts.ex.eex"},
    {"lib/events_a/entries/entries_from.ex", "entries_from.ex.eex"},
    {"priv/repo/migrations/20261204000000_create_entry_amounts.exs",
     "entry_amounts_migration.exs.eex"}
  ]
  @saved "events-apps.tar"
  # EHOS takes a manifest and an assistant document of at most 1 MiB each.
  @max_bytes 1024 * 1024

  # The template's publication of an entry, which the publisher's `changed/3` gives a business key.
  @recorded ~r/(publish\(?:entry_recorded,\s*from: :recorded,\s*fields: \[:entry_id, :amount\])/

  @doc "The applications' names in EHOS, the publisher's first."
  @spec applications() :: [String.t()]
  def applications, do: @applications

  @doc "The image `make/4` builds for `name`."
  @spec image(String.t()) :: String.t()
  def image(name), do: "ehos-events/#{name}:closing"

  @doc "The file `make/4` saves the three images to, in its directory."
  @spec saved() :: String.t()
  def saved, do: @saved

  @doc """
  Makes, builds and saves the three applications in `dir`, with `ehosctl`, the pinned release's
  binary for Linux on Docker's architecture, and the Erlang and Elixir versions `toolchain` names
  (`{erlang, elixir}`), eh-os's own, which the images in `priv/events/` run.

  Options: `:runner`, an `EhosPlatform.CommandRunner`.
  """
  @spec make(Path.t(), Path.t(), {String.t(), String.t()}, keyword()) ::
          :ok | {:error, String.t()}
  # The directory is the developer's or CI's own, named on `mix ehos.events.apps`'s command line.
  # sobelow_skip ["Traversal.FileModule"]
  def make(dir, ehosctl, toolchain, opts \\ []) do
    runner = Keyword.get(opts, :runner, CommandRunnerImpl)
    context = Path.join(dir, "context")
    File.mkdir_p!(context)
    File.cp!(ehosctl, Path.join(context, "ehosctl"))
    secret = Path.join(dir, "github_token")
    # The template's Dockerfile mounts a build secret, which public repositories do not need.
    File.write!(secret, "unused")

    made =
      Enum.reduce_while(@applications, :ok, fn name, :ok ->
        case made(runner, {dir, context, secret, toolchain}, name) do
          :ok -> {:cont, :ok}
          {:error, _reason} = error -> {:halt, error}
        end
      end)

    with :ok <- made do
      step(runner, "the saved images", [
        "save",
        "--output",
        Path.join(dir, @saved) | Enum.map(@applications, &image/1)
      ])
    end
  end

  defp made(runner, {dir, context, secret, {erlang, elixir}}, name) do
    otp = otp(name)
    project = Path.join([dir, "projects", otp])
    manifests = Path.join([dir, "manifests", name])

    with :ok <-
           step(runner, "ehosctl init #{otp}", [
             "build",
             "--file",
             Ehos.Dev.path(@events <> "/init.Dockerfile"),
             "--build-arg",
             "OTP=#{otp}",
             "--build-arg",
             "ERLANG=#{erlang}",
             "--build-arg",
             "ELIXIR=#{elixir}",
             "--output",
             "type=local,dest=#{project}",
             context
           ]),
         :ok <- without_links(project),
         :ok <- write_changed(project, name),
         :ok <-
           step(runner, "#{name}'s manifest", [
             "build",
             "--file",
             Ehos.Dev.path(@events <> "/manifest.Dockerfile"),
             "--output",
             "type=local,dest=#{manifests}",
             project
           ]),
         :ok <- without_links(manifests),
         :ok <- described(manifests, dir, name) do
      step(runner, "#{name}'s image", [
        "build",
        "--tag",
        image(name),
        "--secret",
        "id=github_token,src=#{secret}",
        project
      ])
    end
  end

  # What a build hands back is written by the projects' code, and Docker's local exporter keeps a
  # symbolic link as a link: one in the project would have `write_changed/2` read or write where it
  # points on this machine, and a manifest that is a link would upload what it points to. So a
  # build's files are taken only when none of them is a link.
  # sobelow_skip ["Traversal.FileModule"]
  defp without_links(root) do
    case File.lstat(root) do
      {:ok, %File.Stat{type: :symlink}} ->
        {:error, "#{root} is a symbolic link, which a build's files must not hold"}

      {:ok, %File.Stat{type: :directory}} ->
        root |> File.ls!() |> Enum.map(&Path.join(root, &1)) |> first_error(&without_links/1)

      {:ok, %File.Stat{}} ->
        :ok

      # Nothing handed back: the step after this says what is missing.
      {:error, :enoent} ->
        :ok

      {:error, reason} ->
        {:error, "#{root} could not be read: #{inspect(reason)}"}
    end
  end

  defp first_error(paths, check) do
    Enum.reduce_while(paths, :ok, fn path, :ok ->
      case check.(path) do
        :ok -> {:cont, :ok}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
  end

  # The manifest and the assistant document the manifest's build wrote, beside the images: each a
  # regular file no larger than EHOS takes one, since the projects' code writes it.
  defp described(manifests, dir, name) do
    first_error(["manifest", "assistant"], fn file ->
      from = Path.join(manifests, "ehos.#{file}.json")

      with :ok <- regular(from), do: moved(from, Path.join(dir, "#{name}.#{file}.json"))
    end)
  end

  defp regular(path) do
    case File.lstat(path) do
      {:ok, %File.Stat{type: :regular, size: size}} when size <= @max_bytes ->
        :ok

      {:ok, %File.Stat{type: :regular, size: size}} ->
        {:error, "#{path} is #{size} bytes; at most #{@max_bytes} are taken"}

      {:ok, %File.Stat{type: type}} ->
        {:error, "#{path} is not a regular file: #{type}"}

      # Nothing there: `moved/2` says what is missing.
      {:error, :enoent} ->
        :ok

      {:error, reason} ->
        {:error, "#{path} could not be read: #{inspect(reason)}"}
    end
  end

  defp moved(from, to) do
    case File.rename(from, to) do
      :ok -> :ok
      {:error, reason} -> {:error, "#{from} was not written: #{inspect(reason)}"}
    end
  end

  defp step(runner, what, args) do
    case runner.run("docker", args) do
      {_output, 0} -> :ok
      {:error, :not_found} -> {:error, "#{what}: `docker` is not installed"}
      {output, status} -> {:error, "#{what} failed with exit status #{status}:\n#{tail(output)}"}
    end
  end

  defp tail(output), do: output |> String.split("\n") |> Enum.take(-40) |> Enum.join("\n")

  # The project is one `make/4` generated in its own directory.
  # sobelow_skip ["Traversal.FileModule"]
  defp write_changed(project, name) do
    with {:ok, files} <- changed(project, name, &File.read/1) do
      for {path, source} <- files do
        File.mkdir_p!(Path.dirname(path))
        File.write!(path, source)
      end

      :ok
    end
  end

  @doc """
  What `make/4` changes in the generated project `project` of `name`: each file's path and its
  new source, read with `read` where the change is to a file there.

  The publisher's `entry_recorded` publication gets `idempotent_on: [:entry_id]`, so a
  subscriber's inbox knows an entry published again under a new id (FM-08), and its contract a
  read model of the entries' amounts and a query of it, with their modules and the read model's
  migration, and `record_entry` featured, which the Cluster test of the MCP server asks (D-214).
  Each subscriber gets
  a contract that subscribes to it and notes each entry it takes, with the modules that implement
  its aggregate and its policy (`tools/ehos_dev/priv/events/`).
  """
  @spec changed(Path.t(), String.t(), (Path.t() -> {:ok, String.t()} | {:error, term()})) ::
          {:ok, [{Path.t(), String.t()}]} | {:error, String.t()}
  def changed(project, "events-a", read) do
    path = Path.join(project, "lib/events_a/contracts/entries.ex")

    assigns = [module: "EventsA", otp: "events_a"]

    declaration =
      rendered("entry_amounts_declaration.ex.eex", assigns) <>
        rendered("featured_entry.ex.eex", assigns)

    with {:ok, source} <- read_source(read, path),
         :ok <- recorded(path, source) do
      contract =
        Regex.replace(@recorded, source, fn _match, publish ->
          declaration <> "\n  " <> publish <> ",\n    idempotent_on: [:entry_id]"
        end)

      readers =
        for {file, template} <- @reader do
          {Path.join(project, file), rendered(template, assigns)}
        end

      {:ok, [{path, contract} | readers]}
    end
  end

  def changed(project, name, _read) do
    otp = otp(name)
    assigns = [module: Macro.camelize(otp), name: name]

    {:ok,
     for {file, template} <- @subscriber do
       {Path.join(project, "lib/#{otp}/#{file}"), rendered(template, assigns)}
     end}
  end

  # Each template is this repository's own file, at a fixed path.
  # sobelow_skip ["RCE.EEx"]
  defp rendered(template, assigns),
    do: EEx.eval_file(Ehos.Dev.path(@events <> "/" <> template), assigns: assigns)

  defp recorded(path, source) do
    if Regex.match?(@recorded, source) do
      :ok
    else
      {:error,
       "#{path} no longer publishes :entry_recorded with the fields the closing test expects"}
    end
  end

  defp read_source(read, path) do
    case read.(path) do
      {:ok, source} -> {:ok, source}
      {:error, reason} -> {:error, "#{path} could not be read: #{inspect(reason)}"}
    end
  end

  defp otp(name), do: String.replace(name, "-", "_")
end
