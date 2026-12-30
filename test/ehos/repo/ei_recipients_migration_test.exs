defmodule Ehos.Repo.EiRecipientsMigrationTest do
  # Rolls the migration of the recipients back inside the test's transaction, with every one after
  # it. The DDL locks the tables it touches until the transaction ends, so no other test may run
  # beside it.
  use EhosWeb.ConnCase, async: false

  import Ecto.Query, only: [from: 2]
  import Ehos.AccountsFixtures
  import Ehos.EiRecipientsFixtures
  import EhosWeb.SignInFlow, only: [token: 1]

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.EiRecipients.KeyFile
  alias Ehos.Repo

  @moduletag evidence: "D-EI"

  @version 20_261_229_083_114

  # Each run loads the migration's file again, which redefines its module.
  setup do
    previous = Code.get_compiler_option(:ignore_module_conflict)
    Code.put_compiler_option(:ignore_module_conflict, true)
    on_exit(fn -> Code.put_compiler_option(:ignore_module_conflict, previous) end)
  end

  test "a token request that names no recipient does not stop the rollback, and stays recorded" do
    stranger = stranger_key_file()

    assert %{"error" => "invalid_client"} = stranger |> request() |> json_response(401)
    assert [%Event{actor_id: nil, subject_id: nil} = refusal] = refused_credentials()
    assert refusal.details["client_id"] == "recipient:" <> stranger.recipient_id

    assert List.last(roll_back()) == @version
    assert %{rows: [[nil]]} = Repo.query!("SELECT to_regclass('ei_recipients')")
    assert refused_credentials() == [refusal]
  end

  test "a recipient the audit record names stops the rollback" do
    file = person_fixture() |> Scope.for_person() |> ei_recipient_fixture()

    # No `ei` role runs here, so the recipient's own request is refused, and recorded as its own.
    assert %{"error" => "invalid_target"} = file |> request() |> json_response(400)
    assert [%Event{via: :ei} = refusal] = refused_credentials()
    assert refusal.actor_id == file.recipient_id

    # Each step is a savepoint here, as it commits apart in a rollback: what a step before the one
    # that refuses took away would stay away.
    versions = Ecto.Migrator.migrated_versions(Repo)
    before = columns()

    assert_raise Postgrex.Error, ~r/the audit record names a recipient of ei/, &roll_back/0

    assert Ecto.Migrator.migrated_versions(Repo) == versions
    assert columns() == before
  end

  defp request(file) do
    token(%{
      "grant_type" => "client_credentials",
      "client_assertion_type" => "urn:ietf:params:oauth:client-assertion-type:jwt-bearer",
      "client_assertion" => ei_assertion(file)
    })
  end

  defp refused_credentials do
    Repo.all(from e in Event, where: e.action == "credential.issue" and e.outcome == :refused)
  end

  # Each column of each table, by name.
  defp columns do
    Repo.query!("""
    SELECT table_name, column_name FROM information_schema.columns
    WHERE table_schema = 'public' ORDER BY 1, 2
    """).rows
  end

  defp roll_back,
    do: Ecto.Migrator.run(Repo, :down, to: @version, log: false, migration_lock: false)

  # What anyone can make alone: a key pair EHOS never saw, and an id that names no recipient.
  defp stranger_key_file do
    {_modules, private} = {:okp, :Ed25519} |> JOSE.JWK.generate_key() |> JOSE.JWK.to_map()

    %KeyFile{
      recipient_id: Ecto.UUID.generate(),
      recipient_name: "stranger",
      token_endpoint: "https://ehos.test/oauth/token",
      role_address: ei_address(),
      not_after: ~U[2027-12-28 00:00:00Z],
      private_jwk: Map.put(private, "kid", "stranger")
    }
  end
end
