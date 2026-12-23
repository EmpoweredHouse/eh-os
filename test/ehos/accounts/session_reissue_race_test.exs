defmodule Ehos.Accounts.SessionReissueRaceTest do
  # Two transactions have to see each other: see Ehos.Unboxed.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.SecondFactorFixtures
  import Ehos.Unboxed, only: [await_waiting_on_lock: 3, commit: 1, hold: 1, remove_people: 1]

  alias Ehos.Accounts
  alias Ehos.Accounts.{PersonToken, Scope, SecondFactor}
  alias Ehos.Unboxed

  @moduletag evidence: "#2869"

  setup do
    person = Unboxed.run(fn -> person_fixture() |> set_password() end)
    on_exit(fn -> remove_people([person.id]) end)
    %{person: person, sid: PersonToken.new_sign_in_sid()}
  end

  # D-257: a first phone ends every other session token of the person, an older cookie of the
  # session in use included. A reissue of that older cookie, at the same moment, must not leave a
  # token that still counts one factor.
  test "a reissue of an older cookie, while the first phone is added, leaves no live token", c do
    {older, keep, link} =
      Unboxed.run(fn ->
        older = session_token_with(c.person, {:password, nil}, c.sid)
        keep = session_token_with(c.person, {:password, nil}, c.sid)
        {link, row} = PersonToken.build_email_token(c.person, "second_factor")
        Repo.insert!(row)
        {older, keep, link}
      end)

    # The reissue has read the older token's row, and waits on its sign-in's lock before it
    # inserts the new one.
    holder = hold(fn -> lock_sign_in(c.sid) end)

    {reissue, reissue_backend} =
      Unboxed.async(fn -> Accounts.reissue_person_session_token(older) end)

    await_waiting_on_lock(reissue, reissue_backend, {:advisory, {sign_in_class(), c.sid}})

    secret = SecondFactor.new_app_secret()
    phone = {secret, "Phone", app_code(secret)}
    scope = Unboxed.run(fn -> scope_of(keep) end)

    {added, add_backend} =
      Unboxed.async(fn -> Accounts.add_own_phone(scope, phone, {:link, link}, keep) end)

    # The phone waits for the reissue, which holds the person.
    await_waiting_on_lock(added, add_backend, "transactionid")
    commit(holder)

    reissued = Task.await(reissue)
    assert {:ok, %{recovery_codes: [_ | _]}} = Task.await(added)

    live =
      case reissued do
        {:ok, token} -> Unboxed.run(fn -> Accounts.get_person_by_session_token(token) end)
        :error -> nil
      end

    assert live == nil
    assert {_person, _at} = Unboxed.run(fn -> Accounts.get_person_by_session_token(keep) end)
  end

  # The other order: the phone ends the older token first, while the reissue has read its row and
  # waits for the person.
  test "a reissue of an older cookie that waits for the first phone is refused", c do
    {older, keep, link} =
      Unboxed.run(fn ->
        older = session_token_with(c.person, {:password, nil}, c.sid)
        keep = session_token_with(c.person, {:password, nil}, c.sid)
        {link, row} = PersonToken.build_email_token(c.person, "second_factor")
        Repo.insert!(row)
        {older, keep, link}
      end)

    secret = SecondFactor.new_app_secret()
    phone = {secret, "Phone", app_code(secret)}
    scope = Unboxed.run(fn -> scope_of(keep) end)

    holder =
      hold(fn ->
        {:ok, %{recovery_codes: [_ | _]}} =
          Accounts.add_own_phone(scope, phone, {:link, link}, keep)
      end)

    {reissue, backend} = Unboxed.async(fn -> Accounts.reissue_person_session_token(older) end)
    await_waiting_on_lock(reissue, backend, "transactionid")
    commit(holder)

    assert Task.await(reissue) == :error

    assert Unboxed.run(fn ->
             Repo.all(
               from t in PersonToken,
                 where: t.person_id == ^c.person.id and t.context == "session",
                 select: t.token
             )
           end) == [keep]
  end

  # The session that adds the phone counts its code as a second factor; a reissue of it that read
  # its row before must carry that factor, not the password alone.
  test "a reissue of the session in use, while it adds the first phone, keeps the phone's code",
       c do
    {keep, link} =
      Unboxed.run(fn ->
        keep = session_token_with(c.person, {:password, nil}, c.sid)
        {link, row} = PersonToken.build_email_token(c.person, "second_factor")
        Repo.insert!(row)
        {keep, link}
      end)

    secret = SecondFactor.new_app_secret()
    phone = {secret, "Phone", app_code(secret)}
    scope = Unboxed.run(fn -> scope_of(keep) end)

    # The phone is added, and holds the person until it commits.
    holder =
      hold(fn ->
        {:ok, %{recovery_codes: [_ | _]}} =
          Accounts.add_own_phone(scope, phone, {:link, link}, keep)
      end)

    {reissue, backend} = Unboxed.async(fn -> Accounts.reissue_person_session_token(keep) end)
    await_waiting_on_lock(reissue, backend, "transactionid")
    commit(holder)

    assert {:ok, token} = Task.await(reissue)

    assert {person, _at} = Unboxed.run(fn -> Accounts.get_person_by_session_token(token) end)
    assert person.factors.second == :totp
  end

  defp scope_of(token) do
    {person, _at} = Accounts.get_person_by_session_token(token)
    Scope.for_person(person)
  end

  defp lock_sign_in(sid) do
    _ = Repo.query!("SELECT pg_advisory_xact_lock(hashtext('sign_in_sid'), hashtext($1))", [sid])
    :ok
  end

  # PostgreSQL lists an advisory lock's first key as an unsigned oid.
  defp sign_in_class do
    %{rows: [[class]]} =
      Unboxed.run(fn -> Repo.query!("SELECT hashtext('sign_in_sid')::bigint & 4294967295") end)

    class
  end
end
