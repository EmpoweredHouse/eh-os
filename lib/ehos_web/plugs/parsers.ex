defmodule EhosWeb.Plugs.Parsers do
  @moduledoc """
  Parses the endpoint's request bodies with `Plug.Parsers`, with one exception (D-140): `POST
  /api/v1/mail` with a credential
  an application's workload holds reads a JSON body up to `Ehos.Mail.max_body_bytes/0`, which
  holds the attachments of one message in base64, and decodes it in up to
  `Ehos.Mail.max_parse_heap_words/0` words of heap. Every other request, that route's without a
  workload's credential included, is parsed under `Plug.Parsers`' own limits, 8 MB for a JSON or
  multipart body and 1 MB for a form, or the lower one `EhosWeb.Plugs.TokenBody` sets on its paths.

  The credential is verified here, before the body is read, so a caller without one does not make
  a node read the larger body; `EhosWeb.Plugs.APIAuth` verifies it again, and decides, in the
  router. With a credential that does not verify, or none, a body past the default limit is
  answered as `APIAuth` answers that credential, 401 with its challenge, rather than 413: a
  workload whose credential EHOS no longer accepts, as after its keys rotate, learns to take a new
  one, rather than that a message the larger limit takes is too large.

  A node reads at most `EhosWeb.LargeBodies.limit/0` such bodies past the default 8 MB at a time,
  each until its answer is sent. The first 8 MB of a body are read as any route's; a workload
  whose body goes past them while another holds the node's place is answered 429
  `too_many_calls`, with `Retry-After`, and the rest of its body is not read.
  """

  @behaviour Plug

  alias Ehos.Credentials
  alias Ehos.Workloads
  alias Ehos.Workloads.Workload
  alias EhosWeb.{APIRefusal, LargeBodies}
  alias EhosWeb.Plugs.{APIAuth, OAuthRefusals}

  @mail ["api", "v1", "mail"]
  # Plug.Parsers' own limit for a JSON body.
  @default_length 8_000_000
  @retry_after_seconds 5

  @impl true
  def init(opts) do
    mail =
      opts
      |> Keyword.put(:parsers, [:json])
      |> Keyword.put(:length, Ehos.Mail.max_body_bytes())
      |> Keyword.put(:max_parse_heap_size, Ehos.Mail.max_parse_heap_words())
      |> Keyword.put(
        :body_reader,
        {__MODULE__, :read_mail_body,
         [Keyword.get(opts, :body_reader, {Plug.Conn, :read_body, []})]}
      )
      |> Plug.Parsers.init()

    %{mail: mail, default: Plug.Parsers.init(opts)}
  end

  @impl true
  def call(%Plug.Conn{method: "POST", path_info: @mail} = conn, %{mail: mail, default: default}) do
    case caller(conn) do
      :workload ->
        parse_mail(conn, mail)

      :other ->
        Plug.Parsers.call(conn, default)

      # #980: parsed as any other, and refused by `APIAuth` in the router; but past the default
      # limit, 401 as `APIAuth` answers it rather than 413, since the message may well be one the
      # route takes from a workload whose credential EHOS no longer accepts.
      {:refused, reason} ->
        try do
          Plug.Parsers.call(conn, default)
        rescue
          # The parser read part of the body, which this connection does not know of: over HTTP/1
          # it is closed, as OAuthRefusals closes its own, so nothing left of it is read as the
          # next request.
          Plug.Parsers.RequestTooLargeError ->
            conn |> OAuthRefusals.close() |> APIAuth.unauthorized(reason)
        end
    end
  end

  def call(conn, %{default: default}), do: Plug.Parsers.call(conn, default)

  @doc """
  Reads a workload's message for `Plug.Parsers` through the endpoint's body reader, the given
  `{module, function, args}`: the first 8 MB as any body, and the rest, up to the route's limit,
  only in the node's place for a large body (`EhosWeb.LargeBodies`), held until the answer is
  sent. With the place taken, it throws, and `call/2` answers 429.
  """
  @spec read_mail_body(Plug.Conn.t(), keyword(), {module(), atom(), list()}) ::
          {:ok, binary(), Plug.Conn.t()} | {:more, binary(), Plug.Conn.t()} | {:error, term()}
  def read_mail_body(conn, opts, {module, function, args}) do
    length = Keyword.get(opts, :length, @default_length)

    read = fn conn, length ->
      apply(module, function, [conn, Keyword.put(opts, :length, length) | args])
    end

    case read.(conn, min(length, @default_length)) do
      {:more, first, conn} when length > byte_size(first) ->
        conn |> hold_large_body() |> read.(length - byte_size(first)) |> after_first(first)

      read ->
        read
    end
  end

  defp after_first({status, rest, conn}, first) when status in [:ok, :more],
    do: {status, first <> rest, conn}

  defp after_first(error, _first), do: error

  defp hold_large_body(conn) do
    case LargeBodies.hold(conn) do
      {:ok, conn} -> conn
      :busy -> throw({__MODULE__, :busy, conn})
    end
  end

  # A body the parser refuses, or one it could not decode, gives the node's place back at once:
  # over HTTP/1 the connection's process, which would give it back when it ends, may serve another
  # request.
  defp parse_mail(conn, mail) do
    Plug.Parsers.call(conn, mail)
  rescue
    exception ->
      LargeBodies.release()
      reraise exception, __STACKTRACE__
  catch
    {__MODULE__, :busy, conn} ->
      # The parser read part of the body, so over HTTP/1 the connection ends with this answer.
      conn
      |> OAuthRefusals.close()
      |> APIRefusal.too_many_calls(@retry_after_seconds)
      |> Plug.Conn.halt()
  end

  # A workload's credential, another that verifies (a person's, refused in the router), or why
  # there is none that does.
  defp caller(conn) do
    with {:ok, token} <- APIAuth.bearer(conn),
         {:ok, claims} <- Credentials.verify(token, "ehos") do
      kind(claims)
    else
      {:error, reason} -> {:refused, reason}
    end
  end

  # A workload's own credential names it as `sub`; one it exchanged for a person names it in `act`.
  defp kind(%{"act" => _}), do: :other

  defp kind(%{"sub" => id}),
    do: if(match?(%Workload{}, Workloads.fetch(id)), do: :workload, else: :other)

  defp kind(_claims), do: :other
end
