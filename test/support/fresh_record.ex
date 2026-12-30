defmodule Ehos.FreshRecord do
  @moduledoc """
  An audit record of a test's own, for a test that reads a query's plan.

  On the shared `audit_events`, every test that wrote to it and rolled back leaves its rows dead in
  the pages of the table and of its indexes. `ANALYZE` counts those pages outside any transaction,
  so the planner's costs, and the index it picks, change with what ran before.
  """

  alias Ehos.Repo

  @doc """
  Creates an empty table `audit_events` that this test's transaction reads in place of the shared
  one, with every index the migrations built on it, under its own name. It goes with the
  transaction. The test inserts its rows, then runs `ANALYZE audit_events`.
  """
  @spec create!() :: :ok
  def create! do
    # #2511: 82,000 pages for 20,000 rows on a shared database after a few runs.
    %{rows: indexes} =
      Repo.query!(
        "SELECT indexdef FROM pg_indexes " <>
          "WHERE schemaname = current_schema() AND tablename = 'audit_events'"
      )

    Repo.query!("CREATE TEMPORARY TABLE audit_events (LIKE audit_events INCLUDING DEFAULTS)")

    for [index] <- indexes,
        do:
          Repo.query!(
            String.replace(index, ~r/ ON \S+\.audit_events /, " ON pg_temp.audit_events ")
          )

    :ok
  end
end
