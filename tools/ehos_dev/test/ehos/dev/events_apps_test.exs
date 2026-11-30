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

  describe "make/3" do
    test "makes, changes, describes, builds and saves each application in turn", %{tmp_dir: dir} do
      projects = Path.join(dir, "projects")
      test_pid = self()

      stub(CommandRunnerMock, :run_in, fn in_dir, program, args ->
        send(test_pid, {:ran, in_dir, program, args})

        # `ehosctl init` makes the project, with the template's example contract.
        if program == "env" and Enum.at(args, -2) == "init" do
          otp = List.last(args)
          contracts = Path.join([projects, otp, "lib", otp, "contracts"])
          File.mkdir_p!(contracts)
          File.write!(Path.join(contracts, "entries.ex"), @entries)
        end

        {"", 0}
      end)

      assert EventsApps.make(dir, "/bin/ehosctl", runner: CommandRunnerMock) == :ok

      ran = collected()

      assert [
               {^projects, "env", init_a},
               {_a, "env", manifest_a},
               {_a2, "docker", build_a},
               {^dir, "docker", save_a} | rest
             ] = ran

      assert Enum.take(init_a, -3) == ["/bin/ehosctl", "init", "events_a"]
      assert init_a |> Enum.chunk_every(2) |> Enum.member?(["-u", "MIX_ENV"])
      assert init_a |> Enum.chunk_every(2) |> Enum.member?(["-u", "GITHUB_TOKEN"])

      assert Enum.take(manifest_a, -7) == [
               "mise",
               "exec",
               "--",
               "mix",
               "ehos_contract.manifest",
               "--output",
               Path.join(dir, "events-a.manifest.json")
             ]

      assert ["build", "--tag", "ehos-events/events-a:closing", "--secret", secret, "."] = build_a
      assert secret == "id=github_token,src=#{Path.join(dir, "github_token")}"
      assert File.read!(Path.join(dir, "github_token")) == "unused"

      assert save_a == [
               "save",
               "--output",
               Path.join(dir, "events-a.tar"),
               "ehos-events/events-a:closing"
             ]

      assert length(rest) == 8

      entries = File.read!(Path.join(projects, "events_a/lib/events_a/contracts/entries.ex"))
      assert entries =~ "fields: [:entry_id, :amount],\n    idempotent_on: [:entry_id]"

      for {otp, module} <- [{"events_b", "EventsB"}, {"events_c", "EventsC"}] do
        sightings =
          File.read!(Path.join(projects, "#{otp}/lib/#{otp}/contracts/sightings.ex"))

        assert sightings =~ "defmodule #{module}.Contracts.Sightings do"
        assert sightings =~ "domain: #{module}.Domain"
        assert sightings =~ ~s(subscribe {:"events-a", :entry_recorded, 1}, as: :entry_seen do)
      end
    end

    test "stops at the first step that fails, saying which and what it printed", %{tmp_dir: dir} do
      expect(CommandRunnerMock, :run_in, fn _dir, "env", _args -> {"no network\n", 1} end)

      assert {:error, message} = EventsApps.make(dir, "/bin/ehosctl", runner: CommandRunnerMock)
      assert message =~ "ehosctl init events_a failed with exit status 1"
      assert message =~ "no network"
    end

    test "says which program is missing", %{tmp_dir: dir} do
      expect(CommandRunnerMock, :run_in, fn _dir, "env", _args -> {:error, :not_found} end)

      assert EventsApps.make(dir, "/bin/ehosctl", runner: CommandRunnerMock) ==
               {:error, "ehosctl init events_a: `env` is not installed"}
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
               EventsApps.changed("/p", "events-a", fn _ -> {:error, :enoent} end)

      assert message == "/p/lib/events_a/contracts/entries.ex could not be read: :enoent"
    end
  end

  defp collected(acc \\ []) do
    receive do
      {:ran, dir, program, args} -> collected([{dir, program, args} | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end
end
