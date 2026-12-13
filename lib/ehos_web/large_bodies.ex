defmodule EhosWeb.LargeBodies do
  @moduledoc """
  The bodies past `Plug.Parsers`' default limit that a node reads at once (D-140): at most one, a
  workload's message to `POST /api/v1/mail` (`EhosWeb.Plugs.Parsers`), held from when its body
  passes the default limit until its answer is sent. The body, the heap it is decoded in and what
  it decodes to can take about a third of a node's memory.

  A `Registry` with duplicate keys counts them, one entry for each body, and drops a body's entry
  when its answer is sent, when the parser refuses it, or when its connection's process ends.
  """

  @registry EhosWeb.LargeBodies.Registry
  @limit 1

  @doc "The registry, for the governance plane's supervision tree."
  @spec child_spec(term()) :: Supervisor.child_spec()
  def child_spec(_arg),
    do: Supervisor.child_spec({Registry, keys: :duplicate, name: @registry}, id: __MODULE__)

  @doc "How many bodies past the default limit a node reads at once."
  @spec limit() :: pos_integer()
  def limit, do: @limit

  @doc """
  Holds a place for `conn`'s body until its answer is sent, or answers `:busy`, holding none, when
  #{@limit} already hold one.
  """
  @spec hold(Plug.Conn.t()) :: {:ok, Plug.Conn.t()} | :busy
  def hold(conn) do
    {:ok, _owner} = Registry.register(@registry, :body, nil)

    # Two bodies that register at once may both count the other, and both be refused.
    if length(Registry.lookup(@registry, :body)) > @limit do
      release()
      :busy
    else
      {:ok,
       Plug.Conn.register_before_send(conn, fn conn ->
         release()
         conn
       end)}
    end
  end

  @doc "Gives back the place the calling process holds, if it holds one."
  @spec release() :: :ok
  def release, do: Registry.unregister(@registry, :body)
end
