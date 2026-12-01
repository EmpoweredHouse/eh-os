defmodule Ehos.SignInSessionsTest do
  # D-64, D-89: what ends a sign-in, asked of the context that keeps its rows. Ending sessions keeps
  # each as ended once, whatever the list's repeats; ending a person's sign-ins at one client cuts
  # off their codes not yet exchanged and revokes their refresh families, and leaves another client's.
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

  # The table keeps a redeemed code while its refresh family lives, so a password change's cut-off
  # must not read it whole. ANALYZE writes the table's size in place, so it outlives the sandbox's
  # rollback, and on an empty table every plan is a sequential scan.
  test "a cut-off of a person's sign-ins, or of sessions, finds their codes by an index" do
    rows =
      for n <- 1..20_000 do
        grant = %{
          "client_id" => "ledger/production",
          "subject" => "person-#{n}",
          "claims" => %{"sid" => "session-#{n}"}
        }

        %{
          code_hash: "plan-#{System.unique_integer([:positive])}",
          grant_data: grant,
          consumed_meta: %{"family_id" => "family-#{n}", "subject" => "person-#{n}"},
          expires_at: 4_102_444_800
        }
      end

    for chunk <- Enum.chunk_every(rows, 5_000), do: Repo.insert_all(Code, chunk)
    Repo.query!("ANALYZE sign_in_codes")

    for {criteria, index} <- [
          {[subject: "person-1", client_id: "ledger/production"], "sign_in_codes_subject_index"},
          {[sids: ["session-1", "session-2"]], "sign_in_codes_sid_index"}
        ],
        {delete, flag} = SignInSessions.cut_off_queries(criteria),
        {kind, query} <- [delete_all: delete, update_all: flag] do
      {sql, params} = Repo.to_sql(kind, query)

      plan =
        Repo.query!("EXPLAIN (GENERIC_PLAN, COSTS OFF) " <> sql, params).rows
        |> Enum.map_join("\n", &hd/1)

      assert plan =~ index
      refute plan =~ "Seq Scan"
    end
  end

  test "a cut-off that names no criterion builds no query, so it cannot reach every code" do
    # Empty only at run time, as a caller's criteria would be: the type checker refuses a literal [].
    none = Enum.reject([subject: "person"], fn _criterion -> true end)
    assert_raise FunctionClauseError, fn -> SignInSessions.cut_off_queries(none) end
  end
end
