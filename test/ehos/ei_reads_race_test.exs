defmodule Ehos.EiReadsRaceTest do
  # D-EI: two transactions have to see each other: see Ehos.Unboxed.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.EiRecipientsFixtures

  import Ehos.Unboxed,
    only: [
      await_waiting_on_lock: 2,
      commit: 1,
      committed_person: 2,
      hold: 1,
      remove_on_exit: 1,
      remove_pinned_keys: 0,
      remove_recipient: 1,
      run: 1
    ]

  alias Ehos.Accounts.Scope
  alias Ehos.Credentials
  alias Ehos.EiReads
  alias Ehos.EiRecipients
  alias Ehos.Unboxed

  @moduletag evidence: "D-EI"

  setup {Ehos.Unboxed, :global_bindings_lock}

  setup do
    stub_ei_address()
    name = unique_recipient_name()

    people =
      remove_on_exit(fn _people ->
        remove_pinned_keys()
        remove_recipient(name)
      end)

    # The credential is issued outside the sandbox too, which would keep the recipient's row locked
    # against its removal.
    run(fn ->
      person = committed_person(people, person_fixture())
      bind_role(person, "ehos.administrator")
      admin = Scope.for_person(person)
      file = ei_recipient_fixture(admin, %{"name" => name})

      {:ok, issued} =
        Credentials.issue_for_recipient(
          %{id: file.recipient_id},
          "recipient:" <> file.recipient_id,
          file.private_jwk["kid"],
          ei_address()
        )

      %{credential: issued.token, admin: admin, name: name}
    end)
  end

  test "two first reads at once, with a pseudonym key each, pin one key and refuse the other",
       c do
    [first_key, second_key] = Enum.map(["a1", "b2"], &String.duplicate(&1, 32))

    holder = hold(fn -> {:ok, _catalog} = read(c, first_key) end)
    {second, backend} = Unboxed.async(fn -> read(c, second_key) end)

    # The second found no key pinned either, and waits for the first before it looks again.
    await_waiting_on_lock(second, backend)
    commit(holder)

    assert Task.await(second) == {:error, :pseudonym_key_changed}
    assert run(fn -> EiReads.pinned_fingerprint() end) == first_key
  end

  test "two acceptances at once of the key that the role offers give one new generation", c do
    [pinned, offered] = Enum.map(["a1", "b2"], &String.duplicate(&1, 32))

    run(fn ->
      {:ok, _catalog} = read(c, pinned)
      {:error, :pseudonym_key_changed} = read(c, offered)
    end)

    accept = fn -> EiReads.renew_pseudonym_key(c.admin, offered) end
    holder = hold(fn -> {:ok, %{pinned: ^offered}} = accept.() end)
    {second, backend} = Unboxed.async(accept)

    # The second saw the same offer, and waits for the first before it looks again.
    await_waiting_on_lock(second, backend)
    commit(holder)

    assert Task.await(second) == {:error, :key_not_offered}
    assert {:ok, recipients} = run(fn -> EiRecipients.list(c.admin) end)
    assert [2] = for(r <- recipients, r.name == c.name, do: r.pseudonym_generation)
  end

  defp read(c, fingerprint),
    do: EiReads.catalog(%{"subjectToken" => c.credential, "keyFingerprint" => fingerprint})
end
