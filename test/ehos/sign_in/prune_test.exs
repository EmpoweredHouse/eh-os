defmodule Ehos.SignIn.PruneTest do
  # #162: sign-in's tables are pruned in batches, one bounded statement each, until a batch comes
  # back short, so a backlog larger than a batch is pruned whole in one pass.
  use Ehos.DataCase, async: true

  alias Attesto.Secret
  alias Ehos.SignIn.{ClientAssertion, Code, CodeStore, Prune}

  @moduletag evidence: "D-64"

  defp assertions(jtis, expires_at),
    do: for(jti <- jtis, do: %{client_id: "ledger/production", jti: jti, expires_at: expires_at})

  defp kept(jtis),
    do: Repo.all(from a in ClientAssertion, where: a.jti in ^jtis, select: a.jti, order_by: a.jti)

  # The rows each DELETE this process sends removed, in order, by the repository's telemetry,
  # which runs in the caller.
  defp deleted_by_statement(fun) do
    test = self()
    handler = "prune-test-#{System.unique_integer([:positive])}"

    :ok =
      :telemetry.attach(
        handler,
        [:ehos, :repo, :query],
        fn _event, _measurements, %{query: query, result: result}, _config ->
          with true <- self() == test and query =~ "DELETE FROM",
               {:ok, %{num_rows: rows}} <- result,
               do: send(test, {:deleted, rows})
        end,
        nil
      )

    result =
      try do
        fun.()
      after
        :telemetry.detach(handler)
      end

    {result, received([])}
  end

  defp received(rows) do
    receive do
      {:deleted, n} -> received([n | rows])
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
end
