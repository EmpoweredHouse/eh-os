defmodule EhosWeb.PartsReaders do
  @moduledoc """
  How many requests read a deployment's or a build's parts at once on a node (#1033): at most
  `max/0`. Each holds up to `Ehos.Landscape.max_total_bytes/0` of graph documents, with its
  manifest, while `Ehos.Landscape.read/2` decodes them, and the rates that admit them bound how
  many start, not how many run together.

  `run/1` runs a function in one of the places: a request waits for one up to `wait_ms/0`, and is
  answered `{:error, :busy}` past it. A place is the caller's until its function returns, raises or
  its process ends: the pool monitors whoever holds one (`NimblePool`).
  """

  @behaviour NimblePool

  @max 4
  @wait_ms Application.compile_env(:ehos, [__MODULE__, :wait_ms], 5_000)

  @doc "The most requests reading their parts at once on a node."
  @spec max() :: pos_integer()
  def max, do: @max

  @doc "How long a request waits for a place before it is answered as busy."
  @spec wait_ms() :: pos_integer()
  def wait_ms, do: @wait_ms

  @doc false
  def child_spec(_opts) do
    %{
      id: __MODULE__,
      start:
        {NimblePool, :start_link,
         [[worker: {__MODULE__, nil}, pool_size: @max, name: __MODULE__]]}
    }
  end

  @doc """
  `fun`'s result, run once a place is free; `{:error, :busy}` when none is within `wait_ms/0`.
  """
  @spec run((-> result)) :: result | {:error, :busy} when result: var
  def run(fun) when is_function(fun, 0) do
    NimblePool.checkout!(__MODULE__, :read, fn _from, place -> {fun.(), place} end, @wait_ms)
  catch
    :exit, {:timeout, {NimblePool, :checkout, _args}} -> {:error, :busy}
  end

  @doc """
  `conn` as `fun` gives it, run in a place; past `wait_ms/0`, `conn` answered 429
  `too_many_calls`, with `retry-after`, its parts unread, counted nowhere and not recorded, as a
  rate's refusal is not.
  """
  @spec read(Plug.Conn.t(), (-> Plug.Conn.t())) :: Plug.Conn.t()
  def read(conn, fun) do
    case run(fun) do
      %Plug.Conn{} = conn ->
        conn

      {:error, :busy} ->
        seconds = max(div(@wait_ms, 1000), 1)

        conn
        |> Plug.Conn.put_resp_header("retry-after", Integer.to_string(seconds))
        |> EhosWeb.APIRefusal.refuse(
          :too_many_requests,
          :too_many_calls,
          "Too many calls. Try again in #{seconds} seconds."
        )
    end
  end

  # A place holds nothing: the pool is a count of them, kept by monitoring their holders.
  @impl NimblePool
  def init_worker(pool_state), do: {:ok, :place, pool_state}

  @impl NimblePool
  def handle_checkout(:read, _from, place, pool_state), do: {:ok, place, place, pool_state}
end
