defmodule Ehos.Repo do
  @moduledoc """
  EHOS's Ecto repository, on PostgreSQL. A context queries the tables it owns through it.
  """

  use Boundary, exports: [Migrations, Prune]

  use Ecto.Repo,
    otp_app: :ehos,
    adapter: Ecto.Adapters.Postgres

  alias Ehos.Repo.ChannelBinding
  alias Ehos.Repo.TLS
  alias Ehos.Repo.URL

  @doc """
  The options `config/runtime.exs` gives this repository in production, from the environment
  `env` (`System.get_env/0`'s map): the URL (`Ehos.Repo.URL`), TLS (`Ehos.Repo.TLS`), the channel
  binding from `DATABASE_CHANNEL_BINDING` (`Ehos.Repo.ChannelBinding`, D-240), the pool's size
  from `POOL_SIZE`, 10 unless set, and IPv6 when `ECTO_IPV6` is `true` or `1`.

  Raises `ArgumentError` for what those modules refuse, and when `DATABASE_TLS=disable` comes
  with any channel binding but `disable`: without TLS there is no channel to bind the login to,
  and Postgrex would refuse each connection with no word of why.
  """
  @spec from_env!(%{optional(String.t()) => String.t()}) :: [
          url: String.t(),
          ssl: boolean() | keyword(),
          channel_binding: ChannelBinding.t(),
          pool_size: pos_integer(),
          socket_options: [:inet6]
        ]
  def from_env!(env) do
    url = URL.from_env!(env)
    ssl = TLS.from_env(env["DATABASE_TLS"], env["DATABASE_CA_CERT_FILE"])
    channel_binding = ChannelBinding.from_env!(env, "DATABASE_CHANNEL_BINDING")

    if ssl == false and channel_binding != :disable,
      do:
        raise(
          ArgumentError,
          "DATABASE_TLS=disable leaves no TLS channel to bind the login to. " <>
            "Set DATABASE_CHANNEL_BINDING=disable, or turn TLS on."
        )

    [
      url: url,
      ssl: ssl,
      channel_binding: channel_binding,
      pool_size: String.to_integer(env["POOL_SIZE"] || "10"),
      socket_options: if(env["ECTO_IPV6"] in ~w(true 1), do: [:inet6], else: [])
    ]
  end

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
