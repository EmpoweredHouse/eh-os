defmodule Ehos.SignIn.Prune do
  @moduledoc """
  Deletes a sign-in table's expired rows in batches (#162), for the stores `Ehos.SignIn.Pruner`
  prunes.

  Each statement deletes at most one batch, picked once by a materialized `SELECT … LIMIT … FOR
  UPDATE SKIP LOCKED` the `DELETE` joins, and the batches are repeated until one comes back short.
  After a long backlog — the pruner disabled on every node, or the database away for days — no statement
  then runs past the query timeout or writes the whole backlog's WAL at once, and each pass
  shrinks the table. Rows another pass or a request holds are skipped, so a short batch can also
  mean they are left for the next pass. Every statement is its own transaction: it is called
  outside any.
  """

  import Ecto.Query

  alias Ehos.Repo

  @batch 1_000

  @doc "How many rows one statement deletes at most."
  @spec batch() :: pos_integer()
  def batch, do: @batch

  @doc """
  Deletes the rows of `schema` whose `column` is less than `cutoff`, `batch` rows per statement,
  and returns how many it deleted. `key` names the fields that identify a row.
  """
  @spec delete_before(module(), [atom(), ...], atom(), integer(), keyword()) :: non_neg_integer()
  def delete_before(schema, key, column, cutoff, opts \\ []) do
    # A batch of none would come back short never.
    batch = Keyword.get(opts, :batch, @batch)
    true = is_integer(batch) and batch > 0

    expired =
      from r in schema,
        where: field(r, ^column) < ^cutoff,
        limit: ^batch,
        lock: "FOR UPDATE SKIP LOCKED",
        select: map(r, ^key)

    # The batch is a materialized CTE, run once per statement. As a subquery joined in `USING`,
    # PostgreSQL may run it again for each row of a nested loop, each run skipping the rows the
    # statement already deleted, so one statement could delete far more than a batch.
    [first | rest] = key
    same = dynamic([r, e], field(r, ^first) == field(e, ^first))
    same = Enum.reduce(rest, same, &dynamic([r, e], ^&2 and field(r, ^&1) == field(e, ^&1)))

    query =
      from(r in schema, join: e in "prune_batch", on: ^same)
      |> with_cte("prune_batch", as: ^expired, materialized: true)

    delete_batches(query, batch, 0)
  end

  defp delete_batches(query, batch, deleted) do
    case Repo.delete_all(query) do
      {rows, _returned} when is_integer(rows) and rows < batch -> deleted + rows
      {rows, _returned} when is_integer(rows) -> delete_batches(query, batch, deleted + rows)
    end
  end
end
