defmodule EhosWeb.LargeBodies do
  @moduledoc """
  The bodies past `Plug.Parsers`' default limits that a node reads at once (D-140): at most one, a
  workload's message to `POST /api/v1/mail` past 8 MB or past Plug's default heap
  (`EhosWeb.Plugs.MailBody`). The body, the heap it is decoded in and what it decodes to can take
  about a third of a node's memory.

  A `Registry` with duplicate keys counts them, one entry for each body, and drops a body's entry
  when the request's process ends, which is what frees the body's memory: over HTTP/1, the answer
  closes the connection, so its process does not live on to serve another request; over HTTP/2,
  each request has a process of its own. A body the parser refuses is answered with an error that
  ends the connection too.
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
  Holds a place for `conn`'s body, sent by `holder`, until the calling process ends, with an
  answer that closes an HTTP/1 connection; or answers `{:busy, holders}`, holding none, when
  #{@limit} already hold one, with who sent theirs.
  """
  @spec hold(Plug.Conn.t(), String.t()) :: {:ok, Plug.Conn.t()} | {:busy, [String.t()]}
  def hold(conn, holder) do
    {:ok, _owner} = Registry.register(@registry, :body, holder)
    held = Registry.lookup(@registry, :body)

    # Two bodies that register at once may both count the other, and both be refused.
    if length(held) > @limit do
      release()
      {:busy, for({pid, other} <- held, pid != self(), do: other)}
    else
      {:ok, Plug.Conn.register_before_send(conn, &close/1)}
    end
  end

  defp close(conn) do
    if Plug.Conn.get_http_protocol(conn) in [:"HTTP/1.0", :"HTTP/1.1"],
      do: Plug.Conn.put_resp_header(conn, "connection", "close"),
      else: conn
  end

  @doc "Gives back the place the calling process holds, if it holds one."
  @spec release() :: :ok
  def release, do: Registry.unregister(@registry, :body)
end
