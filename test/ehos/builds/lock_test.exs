defmodule Ehos.Builds.LockTest do
  # D-146 (#1037): deploying a build and removing it are decided under one lock on the build, so a
  # deployment either keeps the build or is refused, never names one being removed. The runtime
  # role may lock no row of a build, so both take its advisory lock: a deployment waits for it, an
  # expiry leaves a build another holds. Two transactions have to see each other: see
  # Ehos.Unboxed.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  import Ehos.Unboxed,
    only: [
      await_waiting_on_lock: 3,
      commit: 1,
      committed_person: 2,
      hold: 1,
      remove_application: 1,
      remove_on_exit: 1
    ]

  alias Ehos.Builds
  alias Ehos.Builds.Build

  @moduletag evidence: "D-146"

  @past ~U[2026-01-01 00:00:00.000000Z]

  setup do
    # Unique beyond this run: other worktrees' tests can share the database, and the cleanup
    # deletes by this name.
    name = "lock#{binary_part(Ecto.UUID.generate(), 0, 8)}"
    people = remove_on_exit(fn _people -> remove_application(name) end)

    build =
      Ehos.Unboxed.run(fn ->
        person = committed_person(people, person_fixture())
        bind_role(person, "ehos.administrator")
        version = submit_manifest!(person, rename_manifest(manifest_fixture(), name))

        Repo.insert!(%Build{
          application_id: version.application_id,
          image: "ghcr.io/acme/office@sha256:" <> String.duplicate("a", 64),
          image_digest: "sha256:" <> String.duplicate("a", 64),
          manifest: "{}",
          manifest_digest: "sha256:" <> String.duplicate("b", 64),
          bundle_digest: String.duplicate("c", 64),
          registered_by_id: person.id,
          registered_at: @past
        })
      end)

    %{build: build}
  end

  # As the governance plane runs: as the runtime role, inside the deployment's transaction.
  defp taken_as_the_runtime_role(id) do
    Repo.transact(fn ->
      Repo.query!("SET LOCAL ROLE ehos_app")
      {:ok, Builds.take(id)}
    end)
  end

  test "a deployment waits for an expiry removing its build, and is refused", c do
    expiry = hold(fn -> {:ok, _removed} = Builds.expire(c.build.id) end)

    {deployment, backend} = Ehos.Unboxed.async(fn -> taken_as_the_runtime_role(c.build.id) end)
    await_waiting_on_lock(deployment, backend, "advisory")
    commit(expiry)

    assert Task.await(deployment) == {:ok, {:error, :build_not_found}}
  end

  # Shared: deployments of one build to several environments at once go on side by side.
  test "two deployments of one build do not wait for each other", c do
    first = hold(fn -> {:ok, :ok} = taken_as_the_runtime_role(c.build.id) end)

    {second, _backend} = Ehos.Unboxed.async(fn -> taken_as_the_runtime_role(c.build.id) end)

    try do
      assert Task.yield(second, 2_000) == {:ok, {:ok, :ok}}
    after
      # A second that waits is the failure; neither transaction is left open for the next test.
      _ = Task.shutdown(second, :brutal_kill)
      commit(first)
    end
  end

  test "an expiry leaves a build a deployment holds, which is kept", c do
    deployment = hold(fn -> {:ok, :ok} = taken_as_the_runtime_role(c.build.id) end)

    assert Ehos.Unboxed.run(fn -> Builds.expire(c.build.id) end) == {:error, :taken}
    commit(deployment)

    assert Ehos.Unboxed.run(fn -> Repo.get(Build, c.build.id) end)
  end
end
