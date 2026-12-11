defmodule Ehos.ReleaseEnvironmentObjectsTest do
  # What writing the objects of environments made before 0.3.0 refuses to write.
  #
  # Not async: making a row from before D-55's bound on names drops the constraint inside the
  # test's transaction, which locks the whole table until the test ends.
  use Ehos.DataCase, async: false

  import ExUnit.CaptureIO
  import Hammox

  alias Ehos.Environments.ClusterMock
  alias Ehos.Release

  setup :verify_on_exit!

  test "writes nothing for a name no namespace can hold, nor for an object being deleted" do
    long = String.duplicate("a", 60)

    # A row made before D-55: the constraint is NOT VALID, so only new rows are held to it.
    Repo.query!("ALTER TABLE environments DROP CONSTRAINT name_fits_a_namespace")

    Repo.query!(
      "INSERT INTO environments (id, name, type, inserted_at, updated_at) VALUES ($1, $2, 'ephemeral', now(), now())",
      [Ecto.UUID.dump!(Ecto.UUID.generate()), long]
    )

    Repo.query!(
      "ALTER TABLE environments ADD CONSTRAINT name_fits_a_namespace CHECK (length(name) <= 54) NOT VALID"
    )

    Ehos.AuthorityFixtures.environment_fixture(%{name: "leaving"})

    mock_environment_status_deleting("leaving")
    mock_no_apply_environment()

    output =
      capture_io(fn ->
        assert_raise RuntimeError, ~r/could not write the objects of/, fn ->
          Release.print_objects()
        end
      end)

    assert output =~ "Could not write the object of #{long}: its name is longer than 54"
    assert output =~ "Could not write the object of leaving: its object is being deleted"
  end

  defp mock_environment_status_deleting(name) do
    stub(ClusterMock, :environment_status, fn ^name ->
      {:ok,
       %{
         type: "ephemeral",
         ready: true,
         reason: nil,
         message: nil,
         clamped: nil,
         deleting: true,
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
       }}
    end)
  end

  defp mock_no_apply_environment,
    do:
      stub(ClusterMock, :apply_environment, fn environment ->
        flunk("wrote #{environment.name}")
      end)
end
