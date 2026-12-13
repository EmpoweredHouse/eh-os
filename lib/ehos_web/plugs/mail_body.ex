defmodule EhosWeb.Plugs.MailBody do
  @moduledoc """
  Reads and decodes a workload's message to `POST /api/v1/mail` for `Plug.Parsers` (D-140), as
  `EhosWeb.Plugs.Parsers` names it: what any JSON body costs, unless the message needs more and
  the node has room for it.

  The first 8 MB are read, and decoded in Plug's default heap of 4 million words, as any route's
  JSON. A body past 8 MB, or one whose JSON needs more heap, as text escaped throughout does,
  takes the node's place for a large body (`EhosWeb.LargeBodies`) first: the rest of a body that
  says its length (`Content-Length`) is then read, up to `Ehos.Mail.max_body_bytes/0`, within 60
  seconds, and decoded in up to
  `Ehos.Mail.max_parse_heap_words/0` words; the place names the workload in
  `conn.private[:ehos_mail_workload]`. With the place taken, it throws
  `{EhosWeb.Plugs.MailBody, :busy, conn, holders}`, and the caller answers 429; a body the parser
  refuses past that raises, as `Plug.Parsers.JSON` raises. The rest is read in chunks, each read
  waiting no longer than the time left.

  The place is held until the request's process ends: over HTTP/1, the answer closes the
  connection, so that the process that read the body, and what it still holds of it, end with it.
  """

  @behaviour Plug.Parsers

  alias EhosWeb.LargeBodies
  alias Plug.Parsers.JSON

  # Plug.Parsers' own limit for a JSON body.
  @first_bytes 8_000_000
  @rest_within 60_000

  @impl true
  def init(opts) do
    reader = Keyword.get(opts, :body_reader, {Plug.Conn, :read_body, []})

    json =
      opts |> Keyword.take([:json_decoder]) |> Keyword.put(:body_reader, {__MODULE__, :kept, []})

    %{
      reader: reader,
      read_opts: Keyword.take(opts, [:read_length, :read_timeout]),
      length: Keyword.fetch!(opts, :length),
      rest_within: Keyword.get(opts, :rest_within, @rest_within),
      default: JSON.init(json),
      large:
        JSON.init(
          Keyword.put(json, :max_parse_heap_size, Keyword.fetch!(opts, :max_parse_heap_size))
        )
    }
  end

  @impl true
  def parse(conn, "application", subtype, headers, state) do
    if subtype == "json" or String.ends_with?(subtype, "+json"),
      do: conn |> read(state, @first_bytes) |> decoded(subtype, headers, state),
      else: {:next, conn}
  end

  def parse(conn, _type, _subtype, _headers, _state), do: {:next, conn}

  @doc false
  # The body `parse/5` read, handed to `Plug.Parsers.JSON` to decode.
  @spec kept(Plug.Conn.t(), keyword()) :: {:ok, binary(), Plug.Conn.t()}
  def kept(%Plug.Conn{private: %{ehos_mail_body: body} = private} = conn, _opts),
    do: {:ok, body, %{conn | private: Map.delete(private, :ehos_mail_body)}}

  # Within the first 8 MB, in Plug's default heap, and past it in the larger one, in the place.
  defp decoded({:ok, body, conn}, subtype, headers, state) do
    json(conn, body, subtype, headers, state.default)
  rescue
    Plug.Parsers.RequestTooLargeError ->
      conn |> held() |> json(body, subtype, headers, state.large)
  end

  # The first read stopped at 8 MB: the rest, in the place, of a body that says its length. A
  # chunked one could keep a read waiting past the deadline, a byte at a time; a shorter first
  # read, as an HTTP/2 stream's that waited past its timeout, is too large, as Plug.Parsers.JSON
  # answers it.
  defp decoded({:more, first, conn}, subtype, headers, state)
       when byte_size(first) >= @first_bytes and state.length > byte_size(first) do
    deadline = System.monotonic_time(:millisecond) + state.rest_within

    if Plug.Conn.get_req_header(conn, "content-length") == [] do
      {:error, :too_large, conn}
    else
      conn
      |> held()
      |> rest(first, state, deadline)
      |> large(subtype, headers, state)
    end
  end

  defp decoded({:more, _part, conn}, _subtype, _headers, _state), do: {:error, :too_large, conn}
  defp decoded({:error, :timeout}, _subtype, _headers, _state), do: raise(Plug.TimeoutError)
  defp decoded({:error, _reason}, _subtype, _headers, _state), do: raise(Plug.BadRequestError)

  defp large({:ok, body, conn}, subtype, headers, state),
    do: json(conn, body, subtype, headers, state.large)

  defp large(read, subtype, headers, state), do: decoded(read, subtype, headers, state)

  defp json(conn, body, subtype, headers, json_state) do
    conn
    |> Plug.Conn.put_private(:ehos_mail_body, body)
    |> JSON.parse("application", subtype, headers, json_state)
  end

  # What is left of the body after `read`, a chunk at a time, until the route's limit or the
  # deadline: a body that comes slowly holds the node's place no longer than that.
  defp rest(conn, read, state, deadline) do
    left = state.length - byte_size(read)

    cond do
      left <= 0 ->
        {:more, read, conn}

      System.monotonic_time(:millisecond) >= deadline ->
        {:error, :timeout}

      true ->
        chunk = min(left, Keyword.get(state.read_opts, :read_length, 1_000_000))
        left_ms = max(deadline - System.monotonic_time(:millisecond), 1)
        wait = min(Keyword.get(state.read_opts, :read_timeout, 15_000), left_ms)
        waited = %{state | read_opts: Keyword.put(state.read_opts, :read_timeout, wait)}
        conn |> read(waited, chunk) |> more(read, state, deadline)
    end
  end

  defp more({:ok, chunk, conn}, read, _state, _deadline), do: {:ok, read <> chunk, conn}

  defp more({:more, chunk, conn}, read, state, deadline),
    do: rest(conn, read <> chunk, state, deadline)

  defp more(error, _read, _state, _deadline), do: error

  defp read(conn, %{reader: {module, function, args}} = state, length) do
    apply(module, function, [conn, Keyword.put(state.read_opts, :length, length) | args])
  end

  # Who sent the body, as the caller puts it in `conn.private[:ehos_mail_workload]`.
  defp held(conn) do
    case LargeBodies.hold(conn, conn.private.ehos_mail_workload) do
      {:ok, conn} -> conn
      {:busy, holders} -> throw({__MODULE__, :busy, conn, holders})
    end
  end
end
