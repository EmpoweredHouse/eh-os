defmodule Ehos.FreshTable do
  @moduledoc """
  A table of a test's own, for a test that reads a query's plan.

  On a shared table, every test that wrote to it and rolled back leaves its rows dead in the pages
  of the table and of its indexes. `ANALYZE` counts those pages outside any transaction, so the
  planner's costs, and the index it picks, change with what ran before.
  """

  alias Ehos.Repo

  @doc """
  Creates an empty table `name` that this test's transaction reads in place of the shared one,
  with every index the migrations built on it, under its own name, and the statistics they told
  `ANALYZE` to keep of each index. It goes with the transaction. The test inserts its rows, then
  runs `ANALYZE` on the table. `name` is written into the statements as it is, so it is a literal
  of the test.
  """
  @spec create!(String.t()) :: :ok
  def create!(name) do
    # #2511: 82,000 pages for 20,000 rows of `audit_events` on a shared database after a few runs.
    %{rows: [_ | _] = indexes} =
      Repo.query!(
        "SELECT indexdef FROM pg_indexes " <>
          "WHERE schemaname = current_schema() AND tablename = $1",
        [name]
      )

    # An index's definition does not say its statistics targets, and a plan can depend on one:
    # `sign_in_codes_family_index` keeps no statistics, so the pruner's batch does not read its
    # tables whole.
    %{rows: targets} =
      Repo.query!(
        "SELECT i.indexrelid::regclass::text, a.attnum, a.attstattarget " <>
          "FROM pg_index i JOIN pg_attribute a ON a.attrelid = i.indexrelid " <>
          "WHERE i.indrelid = to_regclass(current_schema() || '.' || $1) AND a.attstattarget >= 0",
        [name]
      )

    _created = Repo.query!("CREATE TEMPORARY TABLE #{name} (LIKE #{name} INCLUDING DEFAULTS)")

    Enum.each(indexes, fn [index] ->
      Repo.query!(String.replace(index, ~r/ ON \S+\.#{name} /, " ON pg_temp.#{name} "))
    end)

    Enum.each(targets, fn [index, column, target] ->
      Repo.query!("ALTER INDEX pg_temp.#{index} ALTER COLUMN #{column} SET STATISTICS #{target}")
    end)
  end
end
