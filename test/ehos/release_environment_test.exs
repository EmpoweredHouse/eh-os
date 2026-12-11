defmodule Ehos.ReleaseEnvironmentTest do
  use Ehos.DataCase, async: true

  import ExUnit.CaptureIO
  import Ehos.ClusterMocks
  import Hammox

  alias Ehos.Environments
  alias Ehos.Release

  # D-58: the release command writes the environment's object, as the console does.
  setup do
    mock_environment_status_not_found()
    mock_apply_environment(:ok)
    :ok
  end

  test "the release command creates an environment and says so" do
    output =
      capture_io(fn -> assert Release.create_environment("production", "production") == :ok end)

    assert output =~ "Created the production environment production."
    assert Environments.get_environment_by_name("production").type == :production
  end

  @tag evidence: "D-133"
  test "an ephemeral environment it makes expires, after the hours it is given" do
    output = capture_io(fn -> Release.print_environment("uat", "ephemeral", 48) end)

    uat = Environments.get_environment_by_name("uat")
    assert %{type: :ephemeral, application_id: nil, expires_at: %DateTime{} = expires_at} = uat
    assert_in_delta DateTime.diff(expires_at, DateTime.utc_now()), 48 * 3600, 5

    assert output =~
             "Created the ephemeral environment uat, expiring at #{DateTime.to_iso8601(expires_at)}."

    assert_raise ArgumentError, ~r/cannot create environment "eu": not_ephemeral/, fn ->
      Release.print_environment("eu", "production", 48)
    end

    # A changeset's own errors come first, and hours are whole and positive.
    assert_raise ArgumentError, ~r/cannot create environment "qa".*type/, fn ->
      Release.print_environment("qa", "ephemral", 48)
    end

    assert_raise ArgumentError, ~r/cannot create environment "qa": invalid_expiry/, fn ->
      Release.print_environment("qa", "ephemeral", "48")
    end
  end

  test "an environment that is refused raises with the reasons" do
    assert_raise ArgumentError, ~r/cannot create environment "Prod".*name/, fn ->
      Release.print_environment("Prod", "production")
    end

    assert_raise ArgumentError, ~r/cannot create environment "uat".*type/, fn ->
      Release.print_environment("uat", "staging")
    end

    mock_apply_environment({:error, :timeout})

    assert_raise ArgumentError, ~r/cannot create environment "uat": cluster_refused/, fn ->
      Release.print_environment("uat", "production")
    end
  end

  # D-63: 57 less `ehos_`, 40 characters and `_` leaves 11.
  test "an environment too long beside an application with a database says how long it may be" do
    application = Repo.insert!(%Ehos.Applications.Application{name: String.duplicate("c", 40)})

    Repo.insert!(%Ehos.Resources.Binding{
      environment_id:
        Ehos.AuthorityFixtures.environment_fixture(%{type: "production", name: "p"}).id,
      kind: "postgres",
      resource_id: Ehos.ResourcesFixtures.resource_fixture().id,
      application_id: application.id,
      schema: "ehos_#{application.name}_p"
    })

    assert_raise ArgumentError, ~r/name it with at most 11 characters \(D-63\)/, fn ->
      Release.print_environment(String.duplicate("e", 12), "ephemeral")
    end
  end

  describe "writing the objects of environments made before 0.3.0" do
    import Ehos.AuthorityFixtures

    test "writes every current environment's object, and says so for each" do
      staging = environment_fixture(%{name: "staging"})
      production = environment_fixture(%{name: "production", type: "production"})

      removed = environment_fixture(%{name: "old"})
      Repo.update!(Ecto.Changeset.change(removed, removed_at: DateTime.utc_now(:second)))

      # Replaces the module's stub, so a write of the removed one would be seen too.
      mock_apply_environment_reported()

      output = capture_io(fn -> assert Release.print_objects() == :ok end)

      written =
        for _written <- 1..2 do
          assert_received {:written, id}
          id
        end

      assert Enum.sort(written) == Enum.sort([staging.id, production.id])
      refute_received {:written, _removed}
      assert output =~ "Wrote the object of production."
      assert output =~ "Wrote the object of staging."
    end

    test "the release command writes them through the repository it starts, or the one running" do
      environment_fixture(%{name: "staging"})

      output = capture_io(fn -> assert Release.write_environment_objects() == :ok end)
      assert output =~ "Wrote the object of staging."
    end

    test "says which it could not write, and fails" do
      environment_fixture(%{name: "staging"})
      environment_fixture(%{name: "production", type: "production"})

      mock_apply_environment_timeout_for("staging")

      output =
        capture_io(fn ->
          assert_raise RuntimeError, "could not write the objects of staging", fn ->
            Release.print_objects()
          end
        end)

      assert output =~
               "Could not write the object of staging: the Kubernetes API did not answer in time"

      assert output =~ "Wrote the object of production."
    end

    test "leaves out an environment removed while it runs, rather than bring its object back" do
      first = environment_fixture(%{name: "a-first"})
      second = environment_fixture(%{name: "b-second"})

      # The second is removed while the first is being written, after the list was read.
      mock_apply_environment_removing(first, second)

      output = capture_io(fn -> assert Release.print_objects() == :ok end)

      assert_received {:written, "a-first"}
      refute_received {:written, "b-second"}
      refute output =~ "b-second"
    end

    test "confirms a write that timed out by the object, as a creation does" do
      environment_fixture(%{name: "staging"})

      mock_environment_status_after_write("staging", %{
        type: "ephemeral",
        ready: :unknown,
        reason: nil,
        message: nil,
        clamped: nil,
        deleting: false,
        delivery: [],
        parked: %{
          count: 0,
          counts: nil,
          full: false,
          unseen: 0,
          messages: [],
          lost: [],
          requested: []
        }
      })

      mock_apply_environment({:error, :timeout})

      assert capture_io(fn -> assert Release.print_objects() == :ok end) =~
               "Wrote the object of staging."
    end

    test "says when there is nothing to write" do
      assert capture_io(fn -> Release.print_objects() end) =~ "There are no environments."
    end
  end

  # The first answer, before the write, is that there is none; every later one is `status`.
  defp mock_environment_status_after_write(name, status) do
    answers = :counters.new(1, [])

    stub(Ehos.Environments.ClusterMock, :environment_status, fn ^name ->
      :counters.add(answers, 1, 1)
      if :counters.get(answers, 1) == 1, do: {:error, :not_found}, else: {:ok, status}
    end)
  end

  defp mock_apply_environment(answer),
    do: stub(Ehos.Environments.ClusterMock, :apply_environment, fn _environment -> answer end)

  defp mock_apply_environment_timeout_for(name) do
    stub(Ehos.Environments.ClusterMock, :apply_environment, fn
      %{name: ^name} -> {:error, :timeout}
      _other -> :ok
    end)
  end

  defp mock_apply_environment_reported do
    test = self()

    stub(Ehos.Environments.ClusterMock, :apply_environment, fn environment ->
      send(test, {:written, environment.id})
      :ok
    end)
  end

  # Writing `first` removes `second`, and each write says the environment's name.
  defp mock_apply_environment_removing(first, second) do
    test = self()

    stub(Ehos.Environments.ClusterMock, :apply_environment, fn environment ->
      if environment.id == first.id do
        Repo.update!(Ecto.Changeset.change(second, removed_at: DateTime.utc_now(:second)))
      end

      send(test, {:written, environment.name})
      :ok
    end)
  end
end
