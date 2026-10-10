defmodule Ehos.SignIn.Prune do
  @moduledoc """
  Deletes a sign-in table's expired rows in batches (#162), for the stores `Ehos.SignIn.Pruner`
  prunes.

  Each statement deletes at most one batch, the oldest rows picked once by a `SELECT … ORDER BY …
  LIMIT … FOR UPDATE SKIP LOCKED` whose rows the `DELETE` finds by `ctid`, and the batches are
  repeated until one comes back short. After a long backlog — the pruner disabled on every node,
  or the database away for days — no statement then runs past the query timeout or writes the
  whole backlog's WAL at once, and each pass shrinks the table. Rows another pass or a request
  holds are skipped, and a row a request changed after the statement began is locked but not
  deleted, so a short batch can also mean rows are left for the next pass. Every statement is its
  own transaction: it is called outside any.
  """

  import Ecto.Query

  alias Ehos.Repo

  @batch 1_000

  @doc "How many rows one statement deletes at most."
  @spec batch() :: pos_integer()
  def batch, do: @batch

  @doc """
  Deletes the rows of `schema` whose `column` is less than `cutoff`, `batch` rows per statement,
  and returns how many it deleted.

  `where:` narrows the rows deleted with a further condition, an `Ecto.Query.dynamic/2` on the
  table, such as a later cutoff for some of its rows.
  """
  @spec delete_before(module(), atom(), integer(), keyword()) :: non_neg_integer()
  def delete_before(schema, column, cutoff, opts \\ []) do
    # A batch of none would come back short never.
    batch = Keyword.get(opts, :batch, @batch)
    true = is_integer(batch) and batch > 0
    where = Keyword.get(opts, :where)

    # The batch is picked by an `ARRAY(…)` of the locked rows' `ctid`s: an init plan, run once per
    # statement whatever the plan around it, and the rows are then fetched by `ctid`, a TID scan.
    # A subquery joined in `USING` could be run again for each row of a nested loop, each run
    # skipping the rows already deleted, so one statement deleted far more than a batch; a
    # materialized CTE joined on the key ran once, but its generic plan, which knows no `LIMIT`,
    # sequentially scanned the whole table for each batch. A locked row's `ctid` cannot change
    # before the statement ends; a row updated after the statement's snapshot is locked in its new
    # version, which the `DELETE` does not see, so it stays, and the batch comes back short.
    delete_batches(batch_query(schema, column, cutoff, batch, where), batch, 0)
  end

  @doc false
  # The statement that deletes one batch, apart so a test can read its plan.
  @spec batch_query(module(), atom(), integer(), pos_integer(), Ecto.Query.dynamic_expr() | nil) ::
          Ecto.Query.t()
  def batch_query(schema, column, cutoff, batch, where \\ nil) do
    expired =
      from r in narrowed(schema, where),
        where: field(r, ^column) < ^cutoff,
        # Oldest first, so the column's index is the plan's natural way to the batch: without an
        # order, a generic plan, which knows no cutoff, may scan the whole table instead.
        order_by: field(r, ^column),
        limit: ^batch,
        lock: "FOR UPDATE SKIP LOCKED",
        select: fragment("ctid")

    from r in schema, where: fragment("ctid = ANY(ARRAY(?))", subquery(expired))
  end

  defp narrowed(schema, nil), do: schema
  defp narrowed(schema, where), do: from(r in schema, where: ^where)

  defp delete_batches(query, batch, deleted) do
    case Repo.delete_all(query) do
      {rows, _returned} when is_integer(rows) and rows < batch -> deleted + rows
      {rows, _returned} when is_integer(rows) -> delete_batches(query, batch, deleted + rows)
    end
  end
end
