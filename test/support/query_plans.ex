defmodule Ehos.QueryPlans do
  @moduledoc """
  The two plans PostgreSQL may run a statement by, for a test that holds how a query finds its rows.

  A prepared statement is planned with its values (a custom plan), and may settle on a plan made
  without them (a generic plan). A query that is fast by one can read a whole table by the other.
  """

  import ExUnit.Assertions

  alias Ehos.Repo

  @doc """
  The custom and the generic plan of the statement `sql`, as `EXPLAIN` prints each. It runs
  neither. `params` are the statement's values, as `Repo.to_sql/2` returns them: at least one.
  """
  @spec both(String.t(), [term(), ...]) :: [custom: String.t(), generic: String.t()]
  def both(sql, [_ | _] = params),
    do: [custom: custom(sql, params), generic: generic(sql, params)]

  defp custom(sql, params), do: explained("EXPLAIN (COSTS OFF) " <> sql, params)

  # EXPLAIN (GENERIC_PLAN) with values bound still plans with them, so the statement is prepared.
  # A generic plan reads none of the values EXECUTE needs, so they are NULL.
  defp generic(sql, params) do
    name = "query_plan_#{System.unique_integer([:positive])}"
    nulls = Enum.map_join(params, ", ", fn _value -> "NULL" end)

    run("SET LOCAL plan_cache_mode = force_generic_plan")
    run("PREPARE #{name} AS " <> sql)
    plan = explained("EXPLAIN (COSTS OFF) EXECUTE #{name}(#{nulls})", [])

    %{rows: [[generic_plans]]} =
      Repo.query!("SELECT generic_plans FROM pg_prepared_statements WHERE name = $1", [name])

    run("DEALLOCATE #{name}")
    run("SET LOCAL plan_cache_mode = auto")

    assert generic_plans == 1, "not a generic plan:\n#{plan}"
    plan
  end

  defp run(statement) do
    _result = Repo.query!(statement)
    :ok
  end

  defp explained(statement, params),
    do: Enum.map_join(Repo.query!(statement, params).rows, "\n", &hd/1)
end
