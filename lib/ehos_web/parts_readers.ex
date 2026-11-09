defmodule EhosWeb.PartsReaders do
  @moduledoc """
  Bounds how many requests of one caller read a deployment's or a build's parts at once on a
  node. Each holds up to `Ehos.Landscape.max_total_bytes/0` of graph documents, with its
  manifest, while `Ehos.Landscape.read/2` decodes them, and the rates that admit them bound how
  many start, not how many run together.

  A person reads one at a time, and so does a pipeline's credential; a deployment identity's
  credentials read at most four at once, as `EhosWeb.Plugs.RateLimit` counts them, so fresh
  credentials from one repository do not multiply it. A caller past its bound is answered 429
  `too_many_calls` at once, its parts unread. The bound is each caller's own: one reading slowly
  holds back no one else, as a place shared by all callers would. What a node holds in all is
  bounded by how many callers read at once, not by a number of its own.

  A request holds its place from its controller's `call/2` to its answer, in a `Registry` that
  gives it back when the request's process ends.
  """

  alias Ehos.Accounts.Scope

  @doc false
  @spec child_spec(term()) :: Supervisor.child_spec()
  def child_spec(_opts), do: Registry.child_spec(keys: :duplicate, name: __MODULE__)

  @doc """
  The places a caller holds while it reads, each with how many requests may hold it at once.
  """
  @spec bounds(Plug.Conn.t()) :: [{String.t(), pos_integer()}]
  def bounds(%Plug.Conn{assigns: assigns}) do
    case assigns[:current_scope] do
      %Scope{deployment_identity: %{id: id}} ->
        [{"credential:#{assigns[:credential_jti]}", 1}, {"identity:#{id}", 4}]

      %Scope{person: %{id: id}} ->
        [{"person:#{id}", 1}]

      # Refused by the route before any part is read.
      _other ->
        []
    end
  end

  @doc """
  `conn` as `fun` gives it, run while its caller holds a place; past the caller's bound, `conn`
  answered 429 `too_many_calls`, with `retry-after`, its parts unread, counted nowhere and not
  recorded, as a rate's refusal is not.
  """
  @spec read(Plug.Conn.t(), (-> Plug.Conn.t())) :: Plug.Conn.t()
  def read(conn, fun) do
    bounds = bounds(conn)

    Enum.each(bounds, fn {key, _most} ->
      {:ok, _owner} = Registry.register(__MODULE__, key, nil)
    end)

    try do
      if Enum.all?(bounds, fn {key, most} -> Registry.count_match(__MODULE__, key, :_) <= most end),
         do: fun.(),
         else: busy(conn)
    after
      Enum.each(bounds, fn {key, _most} -> Registry.unregister(__MODULE__, key) end)
    end
  end

  defp busy(conn) do
    conn
    |> Plug.Conn.put_resp_header("retry-after", "1")
    |> EhosWeb.APIRefusal.refuse(
      :too_many_requests,
      :too_many_calls,
      "Too many calls. Try again in 1 seconds."
    )
  end
end
