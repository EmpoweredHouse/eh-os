defmodule Ehos.Dev.EventsAppsTest do
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.Dev.CommandRunnerMock
  alias Ehos.Dev.EventsApps

  @moduletag :tmp_dir

  setup :verify_on_exit!

  # The template's publication, as ehos_app 0.42.0 writes it after `mix format`.
  @entries """
  defmodule EventsA.Contracts.Entries do
    publish(:entry_recorded,
      from: :recorded,
      fields: [:entry_id, :amount]
    )

    publish(:entry_flagged,
      from: :flagged,
      fields: [:entry_id]
    )
  end
  """

  setup %{tmp_dir: dir} do
    ehosctl = Path.join(dir, "ehosctl_linux_x64")
    File.write!(ehosctl, "binary")
    %{ehosctl: ehosctl, out: Path.join(dir, "out")}
  end

  describe "make/4" do
    test "makes, changes, describes and builds each application inside Docker builds, then saves them",
         %{ehosctl: ehosctl, out: out} do
      test_pid = self()
      stub(CommandRunnerMock, :run, &built(test_pid, &1, &2))

      assert EventsApps.make(out, ehosctl, {"28.5.0.11", "1.20.5-otp-28"},
               runner: CommandRunnerMock
             ) ==
               :ok

      assert File.read!(Path.join(out, "context/ehosctl")) == "binary"
      assert File.read!(Path.join(out, "github_token")) == "unused"

      [init_a, manifest_a, image_a | rest] = collected()

      assert ["build", "--file", init_file | init_args] = init_a
      assert String.ends_with?(init_file, "priv/events/init.Dockerfile")

      assert init_args == [
               "--build-arg",
               "OTP=events_a",
               "--build-arg",
               "ERLANG=28.5.0.11",
               "--build-arg",
               "ELIXIR=1.20.5-otp-28",
               "--output",
               "type=local,dest=#{Path.join(out, "projects/events_a")}",
               Path.join(out, "context")
             ]

      assert ["build", "--file", manifest_file, "--output", dest, project] = manifest_a
      assert String.ends_with?(manifest_file, "priv/events/manifest.Dockerfile")
      assert dest == "type=local,dest=#{Path.join(out, "manifests/events-a")}"
      assert project == Path.join(out, "projects/events_a")

      assert image_a == [
               "build",
               "--tag",
               "ehos-events/events-a:closing",
               "--secret",
               "id=github_token,src=#{Path.join(out, "github_token")}",
               Path.join(out, "projects/events_a")
             ]

      assert List.last(rest) == [
               "save",
               "--output",
               Path.join(out, "events-apps.tar"),
               "ehos-events/events-a:closing",
               "ehos-events/events-b:closing",
               "ehos-events/events-c:closing"
             ]

      assert length(rest) == 7

      for name <- EventsApps.applications() do
        assert File.read!(Path.join(out, name <> ".manifest.json")) ==
                 ~s({"application":"#{name}"})

        assert File.read!(Path.join(out, name <> ".assistant.json")) ==
                 ~s({"schema":"ehos.assistant/v1"})
      end

      entries = File.read!(Path.join(out, "projects/events_a/lib/events_a/contracts/entries.ex"))
      assert entries =~ "fields: [:entry_id, :amount],\n    idempotent_on: [:entry_id]"

      # The read model and the query the Cluster test of the MCP server asks, before the
      # publications, with the modules that implement them and the read model's table.
      assert entries =~
               ~r/read_model :entry_amounts, .*table: "events_a_entry_amounts".*query :entries_from, .*by: \[:clerk, :auditor\].*param :at_least, :integer.*\n\n  publish\(:entry_recorded,/s

      # The command the Cluster test of the MCP server sees as a tool of its own.
      assert entries =~
               ~r/def exposure\(%EhosContract.Assistant.Capability\{name: :record_entry\}\), do: :featured\n  def exposure\(_capability\), do: :listed\n\n  publish\(:entry_recorded,/s

      a = Path.join(out, "projects/events_a")
      reader = File.read!(Path.join(a, "lib/events_a/entries/entry_amounts.ex"))
      assert reader =~ "use EventsA.Contracts.Entries, read_model: :entry_amounts"
      assert reader =~ "def recorded(%Recorded{"
      assert reader =~ "def flagged(%Flagged{"

      query = File.read!(Path.join(a, "lib/events_a/entries/entries_from.ex"))
      assert query =~ "use EventsA.Contracts.Entries, query: :entries_from"
      assert query =~ "def entries_from(%EntriesFrom{at_least: at_least}, _ctx) do"

      migration =
        File.read!(Path.join(a, "priv/repo/migrations/20261204000000_create_entry_amounts.exs"))

      assert migration =~ "defmodule EventsA.Repo.Migrations.CreateEntryAmounts do"
      assert migration =~ "create table(:events_a_entry_amounts, primary_key: false) do"

      for {otp, module} <- [{"events_b", "EventsB"}, {"events_c", "EventsC"}] do
        sightings =
          File.read!(Path.join(out, "projects/#{otp}/lib/#{otp}/contracts/sightings.ex"))

        assert sightings =~ "defmodule #{module}.Contracts.Sightings do"
        assert sightings =~ "domain: #{module}.Domain"
        assert sightings =~ ~s(subscribe {:"events-a", :entry_recorded, 1}, as: :entry_seen do)

        # Without these the subscriber's inbox raises on every message it is delivered.
        sighting = File.read!(Path.join(out, "projects/#{otp}/lib/#{otp}/sightings/sighting.ex"))
        assert sighting =~ "use #{module}.Contracts.Sightings, aggregate: :sighting"
        assert sighting =~ "def note_sighting(%NoteSighting{"

        policy =
          File.read!(Path.join(out, "projects/#{otp}/lib/#{otp}/sightings/note_seen_entries.ex"))

        assert policy =~ "use #{module}.Contracts.Sightings, policy: :note_seen_entries"
        assert policy =~ "def entry_seen(%EntrySeen{"
      end
    end

    test "stops at the first build that fails, saying which and what it printed",
         %{ehosctl: ehosctl, out: out} do
      expect(CommandRunnerMock, :run, fn "docker", ["build" | _args] -> {"no network\n", 1} end)

      assert {:error, message} =
               EventsApps.make(out, ehosctl, {"28.5.0.11", "1.20.5-otp-28"},
                 runner: CommandRunnerMock
               )

      assert message =~ "ehosctl init events_a failed with exit status 1"
      assert message =~ "no network"
    end

    test "says when a build left no manifest", %{ehosctl: ehosctl, out: out} do
      stub(CommandRunnerMock, :run, fn "docker", ["build", "--file", file | args] ->
        if String.ends_with?(file, "init.Dockerfile"), do: generated(args)
        {"", 0}
      end)

      assert {:error, message} =
               EventsApps.make(out, ehosctl, {"28.5.0.11", "1.20.5-otp-28"},
                 runner: CommandRunnerMock
               )

      assert message =~ "manifests/events-a/ehos.manifest.json was not written"
    end

    test "says when a build left no assistant document", %{ehosctl: ehosctl, out: out} do
      stub(CommandRunnerMock, :run, fn "docker", ["build", "--file", file | args] ->
        if String.ends_with?(file, "init.Dockerfile") do
          generated(args)
        else
          dest = destination(args)
          File.mkdir_p!(dest)
          File.write!(Path.join(dest, "ehos.manifest.json"), "{}")
        end

        {"", 0}
      end)

      assert {:error, message} =
               EventsApps.make(out, ehosctl, {"28.5.0.11", "1.20.5-otp-28"},
                 runner: CommandRunnerMock
               )

      assert message =~ "manifests/events-a/ehos.assistant.json was not written"
    end

    test "refuses a project whose build handed back a symbolic link, and writes nothing through it",
         %{ehosctl: ehosctl, out: out, tmp_dir: dir} do
      outside = Path.join(dir, "outside")
      File.mkdir_p!(outside)

      expect(CommandRunnerMock, :run, fn "docker", ["build", "--file", _file | args] ->
        generated(args)
        contracts = Path.join(destination(args), "lib/events_a/contracts")
        File.rm_rf!(contracts)
        File.ln_s!(outside, contracts)
        {"", 0}
      end)

      assert {:error, message} =
               EventsApps.make(out, ehosctl, {"28.5.0.11", "1.20.5-otp-28"},
                 runner: CommandRunnerMock
               )

      assert message =~ "projects/events_a/lib/events_a/contracts is a symbolic link"
      assert File.ls!(outside) == []
    end

    test "refuses a manifest that is a symbolic link", %{ehosctl: ehosctl, out: out, tmp_dir: dir} do
      secret = Path.join(dir, "secret")
      File.write!(secret, "token")

      stub(CommandRunnerMock, :run, fn "docker", ["build", "--file", file | args] ->
        if String.ends_with?(file, "init.Dockerfile") do
          generated(args)
        else
          dest = destination(args)
          File.mkdir_p!(dest)
          File.ln_s!(secret, Path.join(dest, "ehos.manifest.json"))
        end

        {"", 0}
      end)

      assert {:error, message} =
               EventsApps.make(out, ehosctl, {"28.5.0.11", "1.20.5-otp-28"},
                 runner: CommandRunnerMock
               )

      assert message =~ "manifests/events-a/ehos.manifest.json is a symbolic link"
      refute File.exists?(Path.join(out, "events-a.manifest.json"))
    end

    test "refuses an assistant document larger than EHOS takes, and does not move it",
         %{ehosctl: ehosctl, out: out} do
      stub(CommandRunnerMock, :run, fn
        "docker", ["build", "--file", file | args] ->
          if String.ends_with?(file, "init.Dockerfile") do
            generated(args)
          else
            dest = destination(args)
            File.mkdir_p!(dest)
            File.write!(Path.join(dest, "ehos.manifest.json"), "{}")

            File.write!(
              Path.join(dest, "ehos.assistant.json"),
              :binary.copy("a", 1024 * 1024 + 1)
            )
          end

          {"", 0}

        "docker", _image_or_save ->
          {"", 0}
      end)

      assert {:error, message} =
               EventsApps.make(out, ehosctl, {"28.5.0.11", "1.20.5-otp-28"},
                 runner: CommandRunnerMock
               )

      assert message =~ "manifests/events-a/ehos.assistant.json is 1048577 bytes"
      refute File.exists?(Path.join(out, "events-a.assistant.json"))
    end

    test "refuses an assistant document that is not a regular file", %{ehosctl: ehosctl, out: out} do
      stub(CommandRunnerMock, :run, fn
        "docker", ["build", "--file", file | args] ->
          if String.ends_with?(file, "init.Dockerfile") do
            generated(args)
          else
            dest = destination(args)
            File.mkdir_p!(Path.join(dest, "ehos.assistant.json"))
            File.write!(Path.join(dest, "ehos.manifest.json"), "{}")
          end

          {"", 0}

        "docker", _image_or_save ->
          {"", 0}
      end)

      assert {:error, message} =
               EventsApps.make(out, ehosctl, {"28.5.0.11", "1.20.5-otp-28"},
                 runner: CommandRunnerMock
               )

      assert message =~
               "manifests/events-a/ehos.assistant.json is not a regular file: directory"

      refute File.exists?(Path.join(out, "events-a.assistant.json"))
    end

    test "says Docker is missing", %{ehosctl: ehosctl, out: out} do
      expect(CommandRunnerMock, :run, fn "docker", _args -> {:error, :not_found} end)

      assert EventsApps.make(out, ehosctl, {"28.5.0.11", "1.20.5-otp-28"},
               runner: CommandRunnerMock
             ) == {:error, "ehosctl init events_a: `docker` is not installed"}
    end
  end

  describe "changed/3" do
    test "refuses a publisher whose template no longer publishes the entry as expected" do
      read = fn _path -> {:ok, "defmodule EventsA.Contracts.Entries do\nend\n"} end

      assert {:error, message} = EventsApps.changed("/p", "events-a", read)
      assert message =~ "no longer publishes :entry_recorded"
    end

    test "says when the publisher's contract cannot be read" do
      assert {:error, message} =
               EventsApps.changed("/p", "events-a", fn _path -> {:error, :enoent} end)

      assert message == "/p/lib/events_a/contracts/entries.ex could not be read: :enoent"
    end
  end

  # What each Docker build leaves, as the builds would: the init build the generated project, the
  # manifest build its manifest and its assistant document.
  defp built(test_pid, "docker", args) do
    send(test_pid, {:ran, args})

    case args do
      ["build", "--file", file | rest] ->
        cond do
          String.ends_with?(file, "init.Dockerfile") -> generated(rest)
          String.ends_with?(file, "manifest.Dockerfile") -> described(rest)
        end

      _other ->
        :ok
    end

    {"", 0}
  end

  defp generated(args) do
    "OTP=" <> otp = Enum.find(args, &String.starts_with?(&1, "OTP="))
    project = destination(args)
    contracts = Path.join([project, "lib", otp, "contracts"])
    File.mkdir_p!(contracts)
    File.write!(Path.join(contracts, "entries.ex"), @entries)
  end

  defp described(args) do
    dest = destination(args)
    name = Path.basename(dest)
    File.mkdir_p!(dest)
    File.write!(Path.join(dest, "ehos.manifest.json"), ~s({"application":"#{name}"}))
    File.write!(Path.join(dest, "ehos.assistant.json"), ~s({"schema":"ehos.assistant/v1"}))
  end

  defp destination(args) do
    "type=local,dest=" <> dest = Enum.find(args, &String.starts_with?(&1, "type=local,dest="))
    dest
  end

  defp collected(acc \\ []) do
    receive do
      {:ran, args} -> collected([args | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end
end
