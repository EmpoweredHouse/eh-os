defmodule EhosWeb.Plugs.Parsers do
  @moduledoc """
  Parses the endpoint's request bodies with `Plug.Parsers`, with one exception (D-140): `POST
  /api/v1/mail` with a credential
  an application's workload holds reads a JSON body up to `Ehos.Mail.max_body_bytes/0`, which
  holds the attachments of one message in base64, and decodes it in up to
  `Ehos.Mail.max_parse_heap_words/0` words of heap, past 8 MB or Plug's default heap only in the
  node's one place for a large body. Every other request, that route's without a
  workload's credential included, is parsed under `Plug.Parsers`' own limits, 8 MB for a JSON or
  multipart body and 1 MB for a form, or the lower one `EhosWeb.Plugs.TokenBody` sets on its paths.

  The credential is verified here, before the body is read, so a caller without one does not make
  a node read the larger body; `EhosWeb.Plugs.APIAuth` verifies it again, and decides, in the
  router. With a credential that does not verify, or none, a body past the default limit is
  answered as `APIAuth` answers that credential, 401 with its challenge, rather than 413: a
  workload whose credential EHOS no longer accepts, as after its keys rotate, learns to take a new
  one, rather than that a message the larger limit takes is too large.

  A workload's message costs what any JSON body does, unless it is past 8 MB or needs more than
  Plug's default heap to decode: it then takes the node's one place for a large body
  (`EhosWeb.Plugs.MailBody`, `EhosWeb.LargeBodies`). While another holds it, the message is
  answered 429 `too_many_calls`, with `Retry-After`, and the rest of its body is not read.
  """

  @behaviour Plug

  alias Ehos.Credentials
  alias Ehos.Workloads
  alias Ehos.Workloads.Workload
  alias EhosWeb.APIRefusal
  alias EhosWeb.Plugs.{APIAuth, MailBody, OAuthRefusals}

  require Logger

  @mail ["api", "v1", "mail"]
  # Long enough for the message that holds the place to be sent, as a rule.
  @retry_after_seconds 15

  @impl true
  def init(opts) do
    mail =
      opts
      |> Keyword.put(:parsers, [MailBody])
      |> Keyword.put(:length, Ehos.Mail.max_body_bytes())
      |> Keyword.put(:max_parse_heap_size, Ehos.Mail.max_parse_heap_words())
      |> Plug.Parsers.init()

    %{mail: mail, default: Plug.Parsers.init(opts)}
  end

  @impl true
  def call(%Plug.Conn{method: "POST", path_info: @mail} = conn, %{mail: mail, default: default}) do
    case caller(conn) do
      {:workload, id} ->
        parse_mail(conn, mail, id)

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
