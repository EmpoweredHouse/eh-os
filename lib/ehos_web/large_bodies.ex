defmodule EhosWeb.LargeBodies do
  @moduledoc """
  The bodies past the default limit that a node reads at once, in places of two kinds: `:mail`,
  one for a workload's message to `POST /api/v1/mail` past 8 MB or past Plug's default heap
  (D-140, `EhosWeb.Plugs.MailBody`), which can take about a third of a node's memory; and `:api`,
  two for an API body past 64 KiB from a caller whose credential verifies (D-250,
  `EhosWeb.Plugs.BodyReader`), each up to 1 MiB.

  A `Registry` with duplicate keys counts them, one entry for each body, and drops a body's entry
  when the request's process ends, which is what frees the body's memory: over HTTP/1, the answer
  closes the connection, so its process does not live on to serve another request; over HTTP/2,
  each request has a process of its own. A body the parser refuses is answered with an error that
  ends the connection too.
  """

  alias EhosWeb.Plugs.OAuthRefusals

  @registry EhosWeb.LargeBodies.Registry
  @limits %{mail: 1, api: 2}

  @typedoc "A kind of place: a workload's large message, or a large API body."
  @type kind() :: :mail | :api

  @typedoc "What `read_rest/5` answers, as `Plug.Conn.read_body/2` does."
  @type read() ::
          {:ok, binary(), Plug.Conn.t()} | {:more, binary(), Plug.Conn.t()} | {:error, term()}

  @doc "The registry, for the governance plane's supervision tree."
  @spec child_spec(term()) :: Supervisor.child_spec()
  def child_spec(_arg),
    do: Supervisor.child_spec({Registry, keys: :duplicate, name: @registry}, id: __MODULE__)

  @doc "How many bodies of `kind` a node reads at once."
  @spec limit(kind()) :: pos_integer()
  def limit(kind), do: Map.fetch!(@limits, kind)

  @doc """
  Holds a place of `kind` for `conn`'s body, sent by `holder`, until the calling process ends,
  with an answer that closes an HTTP/1 connection; or answers `{:busy, holders}`, holding none,
  when all places of `kind` are held, or `holder` already holds one, with who sent theirs.
  """
  @spec hold(Plug.Conn.t(), kind(), String.t()) :: {:ok, Plug.Conn.t()} | {:busy, [String.t()]}
  def hold(conn, kind, holder) do
    {:ok, _owner} = Registry.register(@registry, kind, holder)
    held = Registry.lookup(@registry, kind)

    # Two bodies that register at once may both count the other, and both be refused. A holder
    # takes one place of a kind at a time, so one caller cannot hold every place.
    if length(held) > limit(kind) or Enum.count(held, &match?({_pid, ^holder}, &1)) > 1 do
      release(kind)
      {:busy, for({pid, other} <- held, pid != self(), do: other)}
    else
      {:ok, Plug.Conn.register_before_send(conn, &OAuthRefusals.close/1)}
    end
  end

  @doc "Gives back the place of `kind` the calling process holds, if it holds one."
  @spec release(kind()) :: :ok
  def release(kind), do: Registry.unregister(@registry, kind)

  @doc """
  Reads what is left of a body held in a place, after the bytes `read`, with `reader` (a body
  reader's `{module, function, args}`), a chunk at a time, until the body ends, `opts[:length]`
  bytes are read in all, or the monotonic time in milliseconds reaches `deadline`: a body that
  comes slowly holds the place no longer than that. Each read waits at most the time left.
  Answers as `Plug.Conn.read_body/2` does, the whole body read so far with `:ok` or `:more`, and
  `{:error, :timeout}` once the deadline passes.
  """
  @spec read_rest(Plug.Conn.t(), binary(), {module(), atom(), list()}, keyword(), integer()) ::
          read()
  def read_rest(conn, read, reader, opts, deadline) do
    left = Keyword.fetch!(opts, :length) - byte_size(read)

    cond do
      left <= 0 ->
        {:more, read, conn}

      System.monotonic_time(:millisecond) >= deadline ->
        {:error, :timeout}

      true ->
        chunk = min(left, Keyword.get(opts, :read_length, 1_000_000))
        left_ms = max(deadline - System.monotonic_time(:millisecond), 1)
        wait = min(Keyword.get(opts, :read_timeout, 15_000), left_ms)
        read_opts = opts |> Keyword.put(:length, chunk) |> Keyword.put(:read_timeout, wait)
        {module, function, args} = reader

        module
        |> apply(function, [conn, read_opts | args])
        |> more(read, reader, opts, deadline)
    end
  end

  defp more({:ok, chunk, conn}, read, _reader, _opts, _deadline), do: {:ok, read <> chunk, conn}

  defp more({:more, chunk, conn}, read, reader, opts, deadline),
    do: read_rest(conn, read <> chunk, reader, opts, deadline)

  defp more(error, _read, _reader, _opts, _deadline), do: error
end
