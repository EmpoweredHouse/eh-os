defmodule Ehos.SecretsLockTest do
  # #503's second review: deleting a secret and tearing its environment down queue the same path
  # and delete the same row, and each held what the other waited for. A deletion now waits for
  # the environment's row, as a setting does. Two transactions have to see each other: see
  # Ehos.Unboxed.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  import Ehos.Unboxed,
    only: [
      await_waiting_on_lock: 3,
      committed_person: 2,
      remove_application: 1,
      remove_environment: 1,
      remove_on_exit: 1
    ]

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Cluster.SecretStore
  alias Ehos.Environments
  alias Ehos.Secrets

  @moduletag evidence: "D-103"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"

  setup {Ehos.Unboxed, :global_bindings_lock}
  setup {Req.Test, :set_req_test_to_shared}

  setup do
    # Unique beyond this run: other worktrees' tests can share the database, and the cleanup
    # deletes by these names.
    suffix = binary_part(Ecto.UUID.generate(), 0, 8)
    name = "secret#{suffix}"
    environment_name = "secret-#{suffix}"

    Req.Test.stub(SecretStore, fn conn ->
      case conn.method do
        "POST" ->
          Req.Test.json(conn, %{
            "auth" => %{"client_token" => "t"},
            "data" => %{"version" => 1}
          })

        "DELETE" ->
          Plug.Conn.send_resp(conn, 204, "")
      end
    end)

    people =
      remove_on_exit(fn _people ->
        Ehos.Unboxed.run(fn ->
          for statement <- [
                "DELETE FROM secret_versions WHERE secret_id IN " <>
                  "(SELECT id FROM secrets WHERE path LIKE $1)",
                "DELETE FROM secrets WHERE path LIKE $1",
                "DELETE FROM secret_deletions WHERE path LIKE $1"
              ],
              do: Repo.query!(statement, ["environments/#{environment_name}/%"])
        end)

        remove_application(name)
        remove_environment(environment_name)
      end)

    admin =
      Ehos.Unboxed.run(fn ->
        administrator = committed_person(people, person_fixture())
        bind_role(administrator, "ehos.administrator")
        admin = Scope.for_person(administrator)
        _environment = environment_fixture(%{name: environment_name, type: "production"})
        {:ok, _version, :created} = Applications.submit_manifest(admin, manifest(name))

        {:ok, _} = Secrets.set(admin, name, {:environment, environment_name}, "key", "value")
        admin
      end)

    %{admin: admin, name: name, environment: environment_name}
  end

  test "a deletion and a removal of its environment do not wait on each other", c do
    environment = Ehos.Unboxed.run(fn -> Environments.get_environment_by_name(c.environment) end)
    path = "environments/#{c.environment}/#{c.name}/key"
    test = self()

    # A removal as Ehos.Environments takes one down: the environment's row, its secrets' paths
    # queued, and then their rows deleted.
    removal =
      Task.async(fn ->
        Ehos.Unboxed.run(fn ->
          Repo.transact(fn ->
            %{} = Environments.lock_current(environment.id, :update)
            :ok = Secrets.queued([path])
            send(test, :queued)

            receive do
              :go_on -> :ok
            end

            Repo.delete_all(
              from s in Ehos.Secrets.Secret, where: s.environment_id == ^environment.id
            )

            {:ok, :removed}
          end)
        end)
      end)

    assert_receive :queued, 5_000

    {delete, backend} =
      Ehos.Unboxed.async(fn ->
        Secrets.delete(c.admin, c.name, {:environment, c.environment}, "key")
      end)

    await_waiting_on_lock(delete, backend, "transactionid")
    send(removal.pid, :go_on)

    assert Task.await(removal) == {:ok, :removed}
    assert Task.await(delete) == {:error, :not_found}
  end

  defp manifest(name) do
    rename = &String.replace(&1, ~r/\Aledger\./, "#{name}.")

    @v2
    |> File.read!()
    |> Jason.decode!()
    |> Map.put("application", name)
    |> Map.delete("needs")
    |> update_in(["offers", "capabilities"], fn capabilities ->
      Enum.map(capabilities, &%{&1 | "name" => rename.(&1["name"])})
    end)
    |> update_in(["offers", "roles"], fn roles ->
      Enum.map(roles, fn role ->
        %{
          role
          | "name" => rename.(role["name"]),
            "capabilities" => Enum.map(role["capabilities"], rename)
        }
      end)
    end)
    |> Jason.encode!()
  end
end
