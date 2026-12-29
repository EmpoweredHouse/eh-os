defmodule Ehos.EiRecipientsTraceTest do
  # D-266: the database reports a change of a recipient or of its keys that no decision of EHOS
  # explains, and nothing of what EHOS decides about them. It looks for the decision as each
  # transaction commits, so these tests commit: see Ehos.Unboxed. The sandbox is one transaction,
  # where any decision explains any change.
  use Ehos.DataCase, async: false, group: :licensing

  import Ecto.Query, only: [from: 2]
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.EiLicenseFixtures
  import Ehos.EiRecipientsFixtures

  import Ehos.Unboxed,
    only: [committed_person: 2, forget_changes: 0, remove_on_exit: 1, remove_recipient: 1, run: 1]

  alias Ehos.Accounts.Scope
  alias Ehos.Audit
  alias Ehos.Audit.Event
  alias Ehos.EiReads.{PseudonymFingerprint, PseudonymKey}
  alias Ehos.EiRecipients

  @moduletag evidence: "D-EI"

  @pinned String.duplicate("a1", 32)
  @offered String.duplicate("b2", 32)

  setup {Ehos.Unboxed, :global_bindings_lock}

  setup do
    # The sandbox holds the license, and locks who installed it, so that is no person committed below.
    licensor = person_fixture()
    bind_role(licensor, "ehos.administrator")
    :ok = license(start_licensing(), Scope.for_person(licensor))
    stub_ei_address()
    name = unique_recipient_name()
    on_exit(&remove_fingerprints/0)
    people = remove_on_exit(fn _people -> remove_recipient(name) end)

    administrator =
      run(fn ->
        administrator = committed_person(people, person_fixture())
        bind_role(administrator, "ehos.administrator")
        administrator
      end)

    # The fixtures above are changes with no decision beside them.
    :ok = forget_changes()
    %{admin: Scope.for_person(administrator), name: name}
  end

  test "what EHOS decides about a recipient and its keys is traced, and not reported", c do
    run(fn ->
      {:ok, file} = EiRecipients.add(c.admin, %{"name" => c.name})
      {:ok, _second} = EiRecipients.add_key(c.admin, file.recipient_id, %{})

      {:ok, _removed} =
        EiRecipients.remove_key(c.admin, file.recipient_id, file.private_jwk["kid"])

      {:ok, _removed} = EiRecipients.remove(c.admin, file.recipient_id)
    end)

    assert traced() == [
             ["ei_recipients", "insert"],
             ["ei_recipient_keys", "insert"],
             ["ei_recipient_keys", "insert"],
             ["ei_recipient_keys", "update"],
             ["ei_recipients", "update"]
           ]

    assert reports() == []
  end

  test "a renewed pseudonym key, which gives each recipient a generation, is not reported", c do
    run(fn ->
      {:ok, file} = EiRecipients.add(c.admin, %{"name" => c.name})
      # What a read with another key leaves: the key pinned before it, and the refusal's row.
      Repo.insert!(%PseudonymFingerprint{fingerprint: @pinned})

      Audit.refused(
        Scope.recipient(%{id: file.recipient_id}),
        "ei.read",
        :pseudonym_key_changed,
        details: %{"kind" => "catalog", "offered" => @offered}
      )
    end)

    :ok = forget_changes()
    run(fn -> assert {:ok, %{pinned: @offered}} = PseudonymKey.renew(c.admin, @offered) end)

    assert traced() == [["ei_recipients", "update"]]
    assert reports() == []
  end

  test "a recipient and a key added by hand are reported, by what the key is and until when", c do
    file =
      run(fn ->
        {:ok, file} =
          Repo.transact(fn ->
            Repo.query!("SET LOCAL ROLE ehos_app")
            {:ok, ei_recipient_fixture(c.admin, %{"name" => c.name})}
          end)

        file
      end)

    assert [recipient, key] = reports()

    assert Map.take(recipient, ["table", "operation", "row"]) ==
             %{"table" => "ei_recipients", "operation" => "insert", "row" => file.recipient_id}

    assert %{"name" => name} = recipient["values"]
    assert name == c.name

    assert Map.take(key, ["table", "operation", "values"]) == %{
             "table" => "ei_recipient_keys",
             "operation" => "insert",
             "values" => %{
               "kid" => file.private_jwk["kid"],
               "recipient_id" => file.recipient_id,
               "not_after" => file.not_after |> DateTime.to_naive() |> NaiveDateTime.to_iso8601(),
               "added_by_id" => c.admin.person.id
             }
           }

    assert "public_jwk" in key["columns"]
    refute inspect(reports()) =~ file.private_jwk["x"]
  end

  # The second query of docs/audit-api.md, "Before you add new keys for the recipients".
  test "the guide's list gives each change with its decision, and one by hand with none", c do
    file =
      run(fn ->
        {:ok, file} = EiRecipients.add(c.admin, %{"name" => c.name})

        Repo.query!(
          "UPDATE ei_recipient_keys SET not_after = not_after + interval '1 day' WHERE recipient_id = $1",
          [Ecto.UUID.dump!(file.recipient_id)]
        )

        file
      end)

    actor = Ecto.UUID.dump!(c.admin.person.id)

    assert [
             ["ei_recipients", "insert", recipient, "ei_recipient.add", ^actor],
             ["ei_recipient_keys", "insert", key, "ei_recipient.add", ^actor],
             ["ei_recipient_keys", "update", key, nil, nil]
           ] = listed()

    assert recipient == file.recipient_id
  end

  # The table is append-only. The tests connect as a superuser, who can lift its trigger.
  defp remove_fingerprints do
    run(fn ->
      {:ok, :removed} =
        Repo.transact(fn ->
          Repo.query!("SET LOCAL session_replication_role = replica")

          Repo.query!("DELETE FROM ei_pseudonym_fingerprints WHERE fingerprint = ANY($1)", [
            [@pinned, @offered]
          ])

          {:ok, :removed}
        end)
    end)
  end

  defp listed do
    guide = File.read!("docs/audit-api.md")
    [_first, [_all, query]] = Regex.scan(~r/```sql\n(.*?)```/s, guide)

    query = String.replace(query, "change.id, change.changed_at, ", "")
    run(fn -> Repo.query!(query).rows end)
  end

  defp reports do
    run(fn ->
      Repo.all(
        from e in Event,
          where: e.action == "rights.change_outside",
          order_by: fragment("(details->>'change')::bigint"),
          select: e.details
      )
    end)
  end

  defp traced do
    run(fn ->
      Repo.query!("SELECT table_name, operation FROM state_changes ORDER BY id").rows
    end)
  end
end
