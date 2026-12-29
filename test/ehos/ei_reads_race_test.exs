defmodule Ehos.EiReadsRaceTest do
  # D-EI: two transactions have to see each other: see Ehos.Unboxed.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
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
    credential =
      run(fn ->
        person = committed_person(people, person_fixture())
        file = ei_recipient_fixture(Scope.for_person(person), %{"name" => name})

        {:ok, issued} =
          Credentials.issue_for_recipient(
            %{id: file.recipient_id},
            "recipient:" <> file.recipient_id,
            file.private_jwk["kid"],
            ei_address()
          )

        issued.token
      end)

    %{credential: credential}
  end

  test "two first reads at once, with a pseudonym key each, pin one key and refuse the other",
       c do
    [first_key, second_key] = Enum.map(["a1", "b2"], &String.duplicate(&1, 32))
    read = &EiReads.catalog(%{"subjectToken" => c.credential, "keyFingerprint" => &1})

    holder = hold(fn -> {:ok, _catalog} = read.(first_key) end)
    {second, backend} = Unboxed.async(fn -> read.(second_key) end)

    # The second found no key pinned either, and waits for the first before it looks again.
    await_waiting_on_lock(second, backend)
    commit(holder)

    assert Task.await(second) == {:error, :pseudonym_key_changed}
    assert run(fn -> EiReads.pinned_fingerprint() end) == first_key
  end
end
