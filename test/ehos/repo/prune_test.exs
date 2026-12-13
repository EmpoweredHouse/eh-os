defmodule Ehos.Repo.PruneTest do
  # #162: sign-in's tables are pruned in batches, one bounded statement each, until a batch comes
  # back short, so a backlog larger than a batch is pruned whole in one pass.
  # The plan tests write the sign-in tables' statistics with ANALYZE, which outlive the sandbox and
  # are shared: the files whose tests do so run one at a time (:sign_in_statistics).
  use Ehos.DataCase, async: true, group: :sign_in_statistics

  alias Attesto.Secret
  alias Ehos.Repo.Prune
  alias Ehos.SignIn.{ClientAssertion, CodeStore}
  alias Ehos.SignInSessions.{Code, RefreshToken}

  @moduletag evidence: "D-64"

  defp assertions(jtis, expires_at),
    do: for(jti <- jtis, do: %{client_id: "ledger/production", jti: jti, expires_at: expires_at})

  defp kept(jtis),
    do: Repo.all(from a in ClientAssertion, where: a.jti in ^jtis, select: a.jti, order_by: a.jti)

  # The rows each DELETE this process sends removed, in order, by the repository's telemetry,
  # which runs in the caller; with `with_params?`, each with the statement's parameters.
  defp deleted_by_statement(fun, with_params? \\ false) do
    test = self()
    handler = "prune-test-#{System.unique_integer([:positive])}"

    :ok =
      :telemetry.attach(
        handler,
        [:ehos, :repo, :query],
        fn _event, _measurements, %{query: query, params: params, result: result}, _config ->
          with true <- self() == test and query =~ "DELETE FROM",
               {:ok, %{num_rows: rows}} <- result,
               do: send(test, {:deleted, rows, params})
        end,
        nil
      )

    result =
      try do
        fun.()
      after
        :telemetry.detach(handler)
      end

    {result, received([], with_params?)}
  end

  defp received(rows, with_params?) do
    receive do
      {:deleted, n, params} ->
        received([if(with_params?, do: {n, params}, else: n) | rows], with_params?)
    after
      0 -> Enum.reverse(rows)
    end
  end

  test "deletes the rows before the cutoff a batch per statement, until a batch comes back short" do
    now = System.os_time(:second)
    expired = for n <- 1..10, do: "expired-#{String.pad_leading("#{n}", 2, "0")}"
    live = ["live"]
    Repo.insert_all(ClientAssertion, assertions(expired, now - 60) ++ assertions(live, now))

    {deleted, statements} =
      deleted_by_statement(fn ->
        Prune.delete_before(ClientAssertion, :expires_at, now, batch: 3)
      end)

    assert deleted == 10
    assert statements == [3, 3, 3, 1]
    assert kept(expired ++ live) == live
  end

  test "a backlog that is a whole number of batches ends with one empty statement" do
    now = System.os_time(:second)
    expired = for n <- 1..6, do: "expired-#{n}"
    Repo.insert_all(ClientAssertion, assertions(expired, now - 60))

    {deleted, statements} =
      deleted_by_statement(fn ->
        Prune.delete_before(ClientAssertion, :expires_at, now, batch: 3)
      end)

    assert {deleted, statements} == {6, [3, 3, 0]}
    assert kept(expired) == []
  end

  # D-89 keeps the terminal's refresh tokens longer than a workload's, by such a condition.
  test "a further condition keeps its rows, and each batch starts where the one before ended" do
    now = System.os_time(:second)

    kept_rows =
      for n <- 1..4, do: %{client_id: "kept/production", jti: "kept-#{n}", expires_at: now - 200}

    expired = for n <- 1..7, do: "expired-#{n}"

    Repo.insert_all(
      ClientAssertion,
      kept_rows ++
        for({jti, n} <- Enum.with_index(expired, 1), do: hd(assertions([jti], now - 100 + n)))
    )

    {deleted, statements} =
      deleted_by_statement(
        fn ->
          Prune.delete_before(ClientAssertion, :expires_at, now,
            batch: 3,
            where: dynamic([a], a.client_id != "kept/production")
          )
        end,
        true
      )

    assert deleted == 7
    assert [{3, first}, {3, second}, {1, third}] = statements
    assert kept(Enum.map(kept_rows, & &1.jti) ++ expired) == Enum.map(kept_rows, & &1.jti)

    # The rows kept below the first batch are not read again: the second starts at the latest
    # expiry the first deleted, the third at the second's.
    refute (now - 100 + 3) in first
    assert (now - 100 + 3) in second
    assert (now - 100 + 6) in third
  end

  test "a store's prune removes a backlog larger than one batch in one pass" do
    now = System.os_time(:second)
    backlog = 2 * Prune.batch() + 1

    rows =
      for n <- 1..backlog,
          do: %{code_hash: Secret.hash("old-#{n}"), expires_at: now - 3600}

    {^backlog, _rows} = Repo.insert_all(Code, rows)
    recent = Repo.insert!(%Code{code_hash: Secret.hash("recent"), expires_at: now - 60})

    {:ok, statements} = deleted_by_statement(&CodeStore.prune/0)

    assert statements == [Prune.batch(), Prune.batch(), 1]
    assert Repo.all(from c in Code, select: c.code_hash) == [recent.code_hash]
  end

  # The plan tests give their table statistics of its own: ANALYZE writes a table's size in place,
  # so it outlives the sandbox's rollback, and on an empty table every plan is a sequential scan.
  test "a batch's generic plan finds its rows by ctid, without scanning the table" do
    now = System.os_time(:second)
    jtis = for n <- 1..20_000, do: "jti-#{n}"

    for chunk <- Enum.chunk_every(jtis, 5_000),
        do: Repo.insert_all(ClientAssertion, assertions(chunk, now + :rand.uniform(600)))

    Repo.query!("ANALYZE sign_in_client_assertions")
    query = Prune.batch_query(ClientAssertion, :expires_at, now, 3)
    {sql, params} = Repo.to_sql(:delete_all, query)

    # The plan a prepared statement may settle on, which knows neither the cutoff nor the batch.
    plan =
      Repo.query!("EXPLAIN (GENERIC_PLAN, COSTS OFF) " <> sql, params).rows
      |> Enum.map_join("\n", &hd/1)

    assert plan =~ "Tid Scan on sign_in_client_assertions"
    refute plan =~ ~r/Seq Scan on sign_in_client_assertions s0\b/
  end

  test "a batch's generic plan picks expired rows by the column's index, in no heap order" do
    now = System.os_time(:second)

    # Expiries in no order with the heap, half of them past: a scan in heap order would have
    # found a batch as cheaply, and a generic plan, which knows no cutoff, chose one.
    rows =
      for n <- 1..20_000,
          do: %{code_hash: Secret.hash("code-#{n}"), expires_at: now + :rand.uniform(7200) - 3600}

    for chunk <- Enum.chunk_every(rows, 5_000), do: Repo.insert_all(Code, chunk)
    Repo.query!("ANALYZE sign_in_codes")

    {sql, params} = Repo.to_sql(:delete_all, Prune.batch_query(Code, :expires_at, now, 3))

    plan =
      Repo.query!("EXPLAIN (GENERIC_PLAN, COSTS OFF) " <> sql, params).rows
      |> Enum.map_join("\n", &hd/1)

    assert plan =~ "Index Scan using sign_in_codes_expires_at_index"
    refute plan =~ "Seq Scan"
  end

  # As Ehos.SignIn.RefreshStore.prune/0 narrows it: each client's rows by its own limit (D-89,
  # D-113).
  test "a narrowed batch, resumed, still picks its rows by the column's index and finds them by ctid" do
    now = System.os_time(:second)

    rows =
      for n <- 1..20_000 do
        client = if rem(n, 3) == 0, do: "ehosctl", else: "ledger/production"

        %{
          token_hash: Secret.hash("token-#{n}"),
          family_id: "family-#{n}",
          generation: 0,
          data: %{"client_id" => client},
          expires_at: now + :rand.uniform(7200) - 3600
        }
      end

    for chunk <- Enum.chunk_every(rows, 5_000), do: Repo.insert_all(RefreshToken, chunk)
    Repo.query!("ANALYZE sign_in_refresh_tokens")

    narrowing =
      dynamic(
        [t],
        (fragment("?->>'client_id' = ?", t.data, ^"ehosctl") and t.expires_at < ^(now - 600)) or
          (fragment("?->>'client_id' IS DISTINCT FROM ?", t.data, ^"ehosctl") and
             t.expires_at < ^now)
      )

    query = Prune.batch_query(RefreshToken, :expires_at, now, 3, narrowing, now - 1800)
    {sql, params} = Repo.to_sql(:delete_all, query)

    plan =
      Repo.query!("EXPLAIN (GENERIC_PLAN, COSTS OFF) " <> sql, params).rows
      |> Enum.map_join("\n", &hd/1)

    assert plan =~ "Index Scan using sign_in_refresh_tokens_expires_at_index"
    assert plan =~ "Tid Scan on sign_in_refresh_tokens"
    refute plan =~ "Seq Scan"
  end

  # As Ehos.SignIn.CodeStore.prune/0 narrows it: a redeemed code stays while its refresh family has
  # a token, which each row asks of the refresh tokens' table.
  test "the codes' narrowed batch asks each row's family by its index, without scanning either table" do
    now = System.os_time(:second)

    codes =
      for n <- 1..20_000 do
        %{
          code_hash: Secret.hash("plan-code-#{n}"),
          consumed_meta: %{"family_id" => "plan-family-#{n}", "subject" => "s"},
          expires_at: now + :rand.uniform(7200) - 3600
        }
      end

    tokens =
      for n <- 1..20_000 do
        %{
          token_hash: Secret.hash("plan-token-#{n}"),
          family_id: "plan-family-#{n}",
          generation: 0,
          data: %{"client_id" => "ledger/production"},
          expires_at: now + 3600
        }
      end

    for chunk <- Enum.chunk_every(codes, 5_000), do: Repo.insert_all(Code, chunk)
    for chunk <- Enum.chunk_every(tokens, 5_000), do: Repo.insert_all(RefreshToken, chunk)
    Repo.query!("ANALYZE sign_in_codes")
    Repo.query!("ANALYZE sign_in_refresh_tokens")

    {cutoff, prunable} = CodeStore.prunable(now)

    {sql, params} =
      Repo.to_sql(:delete_all, Prune.batch_query(Code, :expires_at, cutoff, 3, prunable))

    plan =
      Repo.query!("EXPLAIN (GENERIC_PLAN, COSTS OFF) " <> sql, params).rows
      |> Enum.map_join("\n", &hd/1)

    assert plan =~ "Index Scan using sign_in_codes_expires_at_index"
    assert plan =~ "sign_in_refresh_tokens_family_id_generation_index"
    refute plan =~ "Seq Scan"
  end
end
