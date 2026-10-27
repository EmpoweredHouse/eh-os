defmodule EhosWeb.Plugs.SandboxedMailbox do
  @moduledoc """
  Sandboxes the HTML of a message in development's mailbox, `/dev/mailbox/:id/html`, which Swoosh
  serves as it was sent, on the console's own origin. Since an application's HTML is sent as written
  (D-140, amended by #1023), a script in it would otherwise run with the session of the developer
  reading their mail. The policy's `sandbox` gives the page an origin of its own and no scripts; its
  styles and images are a message's, so they are let through.
  """

  @behaviour Plug

  @policy "sandbox; default-src 'none'; style-src 'unsafe-inline'; img-src * data:; " <>
            "font-src * data:"

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(%Plug.Conn{path_info: ["dev", "mailbox", _id, "html"]} = conn, _opts),
    do: Plug.Conn.put_resp_header(conn, "content-security-policy", @policy)

  def call(conn, _opts), do: conn
end
