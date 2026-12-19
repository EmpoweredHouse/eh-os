defmodule EhosWeb.Plugs.Parsers do
  @moduledoc """
  Parses the endpoint's request bodies with `Plug.Parsers`, through `EhosWeb.Plugs.BodyReader`
  (D-250): every body is read up to 64 KiB, and past that only an API request whose credential
  verifies reads on, up to the parser's own limit, in one of the node's places for a large API
  body. An API request without such a credential is answered past 64 KiB as
  `EhosWeb.Plugs.APIAuth` answers it, 401 with its challenge, rather than 413: a workload whose
  credential EHOS no longer accepts, as after its keys rotate, learns to take a new one (#980).
  With every place held, the request is answered 429 `too_many_calls`, with `Retry-After`.

  One exception (D-140): `POST /api/v1/mail` with a credential an application's workload holds
  reads a JSON body up to `Ehos.Mail.max_body_bytes/0`, which holds the attachments of one
  message in base64, and decodes it in up to `Ehos.Mail.max_parse_heap_words/0` words of heap.
  Its first 8 MB are read in Plug's default heap; past 8 MB or that heap, only in the node's one
  place for a large message (`EhosWeb.Plugs.MailBody`, `EhosWeb.LargeBodies`). While another
  holds it, the message is answered 429 `too_many_calls`, with `Retry-After`, and the rest of its
  body is not read. The credential is verified here, before the body is read, and
  `EhosWeb.Plugs.APIAuth` verifies it again, and decides, in the router.
  """

  @behaviour Plug

  alias Ehos.Credentials
  alias Ehos.Workloads
  alias Ehos.Workloads.Workload
  alias EhosWeb.APIRefusal
  alias EhosWeb.Plugs.{APIAuth, BodyReader, MailBody, OAuthRefusals}

  require Logger

  @mail ["api", "v1", "mail"]
  # Long enough for the message that holds the place to be sent, as a rule.
  @retry_after_seconds 15

  @impl true
  def init(opts) do
    mail =
      opts
      |> Keyword.put(:parsers, [MailBody])
      |> Keyword.put(:body_reader, {Plug.Conn, :read_body, []})
      |> Keyword.put(:length, Ehos.Mail.max_body_bytes())
      |> Keyword.put(:max_parse_heap_size, Ehos.Mail.max_parse_heap_words())
      |> Plug.Parsers.init()

    %{mail: mail, default: Plug.Parsers.init(opts)}
  end

  @impl true
  def call(%Plug.Conn{method: "POST", path_info: @mail} = conn, %{mail: mail, default: default}) do
    case caller(conn) do
      {:workload, id} -> parse_mail(conn, mail, id)
      # #980: past 64 KiB, `BodyReader` answers a credential that does not verify as `APIAuth`
      # does, 401 rather than 413, since the message may well be one the route takes from a
      # workload whose credential EHOS no longer accepts.
      _other -> parse(conn, default)
    end
  end

  def call(conn, %{default: default}), do: parse(conn, default)

  defp parse(conn, default) do
    Plug.Parsers.call(conn, default)
  catch
    {BodyReader, _refusal, _conn, _detail} = thrown -> BodyReader.refusal(thrown)
  end

  # Throwing is the one way out of `Plug.Parsers` that is not one of its own refusals. A body the
  # parser refuses raises, and the connection, its process and its place end with the answer.
  defp parse_mail(conn, mail, workload) do
    conn
    |> Plug.Conn.put_private(:ehos_mail_workload, workload)
    |> Plug.Parsers.call(mail)
  catch
    {MailBody, :busy, conn, holders} ->
      Logger.warning(
        "A large message of workload #{workload} was refused: the node reads one of " <>
          "workload #{Enum.join(holders, ", ")}"
      )

      # Part of the body is unread, so over HTTP/1 the connection ends with this answer.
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
    do: if(match?(%Workload{}, Workloads.fetch(id)), do: {:workload, id}, else: :other)

  defp kind(_claims), do: :other
end
