defmodule Ehos.SignIn.EndConsoleSessionTest do
  # D-64: a console session is its sign-in id, so ending it ends what it signed in to through EHOS
  # and every token it was reissued as, and no other session's.
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures

  alias Ehos.Accounts
  alias Ehos.SignIn
  alias Ehos.SignInSessions.EndedSession

  @moduletag evidence: "D-64"

  test "ends the session's sign-ins and deletes every token it was reissued as" do
    person = person_fixture()
    token = Ehos.AccountsFixtures.person_session_token(person)
    sid = Accounts.session_sign_in_sid(token)
    {:ok, reissued} = Accounts.reissue_person_session_token(token)
    other = Ehos.AccountsFixtures.person_session_token(person)

    assert {:ok, ended} = SignIn.end_console_session(reissued)
    assert ended |> Enum.map(& &1.token) |> Enum.sort() == Enum.sort([token, reissued])

    assert Accounts.get_person_by_session_token(token) == nil
    assert Accounts.get_person_by_session_token(reissued) == nil
    assert {%{id: id}, _inserted_at} = Accounts.get_person_by_session_token(other)
    assert id == person.id
    assert Repo.get(EndedSession, sid)
  end

  test "deletes a session's token alone when the session has no sign-in id" do
    person = person_fixture()
    token = Ehos.AccountsFixtures.person_session_token(person)

    Repo.update_all(Ecto.Query.where(Ehos.Accounts.PersonToken, person_id: ^person.id),
      set: [sign_in_sid: nil]
    )

    assert Accounts.session_sign_in_sid(token) == nil
    assert {%{id: id}, _inserted_at} = Accounts.get_person_by_session_token(token)
    assert id == person.id
    other = Ehos.AccountsFixtures.person_session_token(person)

    assert SignIn.end_console_session(token) == {:ok, []}

    assert Accounts.get_person_by_session_token(token) == nil
    assert {%{id: ^id}, _inserted_at} = Accounts.get_person_by_session_token(other)
  end

  test "does nothing for a token of no session" do
    assert SignIn.end_console_session(:crypto.strong_rand_bytes(32)) == {:ok, []}
  end
end
