defmodule Ehos.SignInSessionsTest do
  # D-64, D-89: what ends a sign-in, asked of the context that keeps its rows. Ending sessions keeps
  # each as ended once, whatever the list's repeats; ending a person's sign-ins at one client spends
  # their codes not yet exchanged and revokes their refresh families, and leaves another client's.
  use Ehos.DataCase, async: true

  alias Ehos.SignInSessions
  alias Ehos.SignInSessions.{Code, EndedSession, RefreshToken, RevokedFamily}

  @moduletag evidence: "D-64"

  defp code!(client_id, subject, sid \\ nil) do
    Repo.insert!(%Code{
      code_hash: Ecto.UUID.generate(),
      data: %{"client_id" => client_id, "subject" => subject, "claims" => %{"sid" => sid}},
      expires_at: 4_102_444_800
    })
  end

  defp token!(client_id, subject, sid \\ nil) do
    Repo.insert!(%RefreshToken{
      token_hash: Ecto.UUID.generate(),
      family_id: Ecto.UUID.generate(),
      generation: 0,
      data: %{"client_id" => client_id, "subject" => subject, "claims" => %{"sid" => sid}},
      expires_at: 4_102_444_800,
      consumed: false
    })
  end

  defp cut_off?(%Code{code_hash: hash}), do: Repo.get(Code, hash) == nil
  defp kept?(%RefreshToken{token_hash: hash}), do: Repo.get(RefreshToken, hash) != nil

  defp ended(sids), do: Repo.all(from e in EndedSession, where: e.sid in ^sids, select: e.sid)

  test "ends no session for none, and each session once whatever the list repeats" do
    [a, b] = for _ <- 1..2, do: Ecto.UUID.generate()
    assert SignInSessions.end_sessions([]) == :ok
    assert ended([a, b]) == []

    code = code!("office/production", Ecto.UUID.generate(), a)
    token = token!("office/production", Ecto.UUID.generate(), a)
    other = token!("office/production", Ecto.UUID.generate(), b)

    assert SignInSessions.end_sessions([a, a]) == :ok

    assert ended([a, b]) == [a]
    assert SignInSessions.session_ended?(a)
    refute SignInSessions.session_ended?(b)
    assert cut_off?(code)
    refute kept?(token)
    assert kept?(other)
  end

  @tag evidence: "D-89"
  test "ends a person's sign-ins at one client, codes cut off and families revoked, and no other" do
    person = Ecto.UUID.generate()
    terminal = SignInSessions.terminal_client_id()
    code = code!(terminal, person)
    token = token!(terminal, person)
    elsewhere = token!("office/production", person)
    someone_else = token!(terminal, Ecto.UUID.generate())

    {:ok, :ok} =
      Repo.transact(fn ->
        :ok = SignInSessions.lock_terminals(person, :exclusive)
        {:ok, SignInSessions.end_subject(terminal, person)}
      end)

    assert cut_off?(code)
    refute kept?(token)
    assert Repo.get(RevokedFamily, token.family_id)
    assert kept?(elsewhere)
    assert kept?(someone_else)
  end
end
