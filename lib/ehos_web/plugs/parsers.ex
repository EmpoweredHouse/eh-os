defmodule EhosWeb.Plugs.Parsers do
  @moduledoc """
  The endpoint's `Plug.Parsers`, with one exception (D-140): `POST /api/v1/mail` reads a JSON body
  up to `Ehos.Mail.max_body_bytes/0`, which holds the attachments of one message in base64. Every
  other request is parsed under `Plug.Parsers`' own limit of 8 MB, as before, so only that route,
  which only a workload's credential passes, reads a larger body.
  """

  @behaviour Plug

  @mail ["api", "v1", "mail"]

  @impl true
  def init(opts) do
    %{
      default: Plug.Parsers.init(opts),
      mail: Plug.Parsers.init(Keyword.put(opts, :length, Ehos.Mail.max_body_bytes()))
    }
  end

  @impl true
  def call(%Plug.Conn{method: "POST", path_info: @mail} = conn, %{mail: mail}),
    do: Plug.Parsers.call(conn, mail)

  def call(conn, %{default: default}), do: Plug.Parsers.call(conn, default)
end
