defmodule EhosWeb.Plugs.BodyReader do
  @moduledoc """
  Reads a request's body for `Plug.Parsers` and `EhosWeb.Plugs.RawBody`, so that no caller makes
  a node read or decode more than 64 KiB without a credential, nor more than a few large bodies
  at once with one (D-250).

  Every body is read up to 64 KiB, whatever the parser's own limit. Past that, only a request to
  the API (`/api/…`) whose bearer credential verifies reads on, up to the parser's limit (1 MiB
  for JSON, a document's own for `RawBody`), and only once it holds one of the node's places for
  a large API body (`EhosWeb.LargeBodies`); the rest must say its length in `Content-Length` and
  arrive within 60 seconds. Otherwise the read stops at 64 KiB, and the parser refuses the body
  as too large, unless the reader throws first:

    * `{EhosWeb.Plugs.BodyReader, :unauthorized, conn, reason}`: an API request whose credential
      does not verify, or that has none, answered 401 as `EhosWeb.Plugs.APIAuth` would answer it
      in the router, rather than 413, as `EhosWeb.Plugs.Parsers` answers the mail route (#980);
    * `{EhosWeb.Plugs.BodyReader, :busy, conn, holders}`: every place is held, answered 429 with
      `Retry-After`.

  `refusal/1` gives both answers; each closes an HTTP/1 connection, since the rest of the body is
  unread. The token, revocation and userinfo endpoints' bodies are read by
  `EhosWeb.Plugs.TokenBody`.

      plug Plug.Parsers, ..., body_reader: {EhosWeb.Plugs.BodyReader, :read_body, []}
  """

  alias Ehos.Credentials
  alias EhosWeb.APIRefusal
  alias EhosWeb.LargeBodies
  alias EhosWeb.Plugs.{APIAuth, OAuthRefusals, TokenBody}

  require Logger

  @default_bytes 65_536
  @api_bytes 1_048_576
  @rest_within 60_000
  # Long enough for the body that holds the place to be sent, as a rule.
  @retry_after_seconds 15

  @typedoc "A refusal `read_body/2` throws, for `refusal/1` to answer."
  @type thrown() ::
          {__MODULE__, :unauthorized, Plug.Conn.t(), atom()}
          | {__MODULE__, :busy, Plug.Conn.t(), [String.t()]}

  @doc "The most of any request's body that is read without a credential: 64 KiB."
  @spec default_bytes() :: pos_integer()
  def default_bytes, do: @default_bytes

  @doc "The most of a JSON body the API reads from a caller whose credential verifies: 1 MiB."
  @spec api_bytes() :: pos_integer()
  def api_bytes, do: @api_bytes

  @doc """
  Reads the body as `Plug.Conn.read_body/2` does, up to `opts[:length]`, but past 64 KiB only for
  an API request whose credential verifies, in one of the node's places; throws `t:thrown/0`
  where the moduledoc says.
  """
  @spec read_body(Plug.Conn.t(), keyword()) :: LargeBodies.read()
  def read_body(%Plug.Conn{method: "POST", path_info: path} = conn, opts) do
    if TokenBody.path?(path), do: TokenBody.read_body(conn, opts), else: read(conn, opts)
  end

  def read_body(conn, opts), do: read(conn, opts)

  @doc "The answer to what `read_body/2` threw, which ends the request."
  @spec refusal(thrown()) :: Plug.Conn.t()
  def refusal({__MODULE__, :unauthorized, conn, reason}) do
    conn |> OAuthRefusals.close() |> APIAuth.unauthorized(reason) |> Plug.Conn.halt()
  end

  def refusal({__MODULE__, :busy, conn, holders}) do
    Logger.warning(
      "A large body to #{conn.request_path} was refused: the node reads those of " <>
        Enum.join(holders, ", ")
    )

    conn
    |> OAuthRefusals.close()
    |> APIRefusal.too_many_calls(@retry_after_seconds)
    |> Plug.Conn.halt()
  end

  defp read(conn, opts) do
    length = Keyword.get(opts, :length, 8_000_000)
    first = min(length, @default_bytes)

    conn
    |> Plug.Conn.read_body(Keyword.put(opts, :length, first))
    |> past_default(length, opts)
  end

  # The first read stopped at 64 KiB, on a route that takes more: the rest, for an API caller
  # whose credential verifies, in a place. A body that does not say its length could keep a read
  # waiting past the deadline, a byte at a time, and one that says a length past the limit would
  # take a place only to be refused: both are too large, read no further.
  defp past_default({:more, first, %Plug.Conn{path_info: ["api" | _]} = conn}, length, opts)
       when length > @default_bytes and byte_size(first) >= @default_bytes do
    holder = caller!(conn)

    if within?(conn, length) do
      deadline = System.monotonic_time(:millisecond) + @rest_within

      conn
      |> held!(holder)
      |> LargeBodies.read_rest(first, {Plug.Conn, :read_body, []}, opts, deadline)
    else
      {:more, first, conn}
    end
  end

  defp past_default(read, _length, _opts), do: read

  # Whether the body says its length, and the length is within the route's limit.
  defp within?(conn, length) do
    case Plug.Conn.get_req_header(conn, "content-length") do
      [declared] -> match?({bytes, ""} when bytes <= length, Integer.parse(declared))
      _none -> false
    end
  end

  # Who sent the body: the subject and the credential, verified as `EhosWeb.Plugs.APIAuth`
  # verifies it before it decides. A credential that verifies always names its subject. A place
  # is held by one credential at a time, so the replicas of a workload, or pipelines, each with
  # a credential of its own, do not refuse each other.
  defp caller!(conn) do
    with {:ok, token} <- APIAuth.bearer(conn),
         {:ok, %{"sub" => sub} = claims} <- Credentials.verify(token, "ehos") do
      "#{sub} (credential #{claims["jti"]})"
    else
      {:error, reason} -> throw({__MODULE__, :unauthorized, conn, reason})
    end
  end

  defp held!(conn, holder) do
    case LargeBodies.hold(conn, :api, holder) do
      {:ok, conn} -> conn
      {:busy, holders} -> throw({__MODULE__, :busy, conn, holders})
    end
  end
end
