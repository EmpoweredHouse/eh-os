defmodule Ehos.Repo do
  @moduledoc """
  EHOS's Ecto repository, on PostgreSQL. A context queries the tables it owns through it.
  """

  use Boundary, exports: [Migrations, Prune]

  use Ecto.Repo,
    otp_app: :ehos,
    adapter: Ecto.Adapters.Postgres

  @doc """
  Runs `fun` on `pool`, a pool of this repository started under its own name or given by its pid, such as the internal
  listener's (D-149, D-214), and returns what it returns; on the default pool when `pool` is nil.
  Every query `fun` makes in this process goes to that pool.
  """
  @spec on_pool(atom() | pid() | nil, (-> result)) :: result when result: term()
  def on_pool(nil, fun) when is_function(fun, 0), do: fun.()

  def on_pool(pool, fun) when (is_atom(pool) or is_pid(pool)) and is_function(fun, 0) do
    previous = put_dynamic_repo(pool)

    try do
      fun.()
    after
      put_dynamic_repo(previous)
    end
  end
end
