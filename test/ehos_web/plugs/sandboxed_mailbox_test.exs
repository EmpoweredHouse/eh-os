defmodule EhosWeb.Plugs.SandboxedMailboxTest do
  # D-140, amended by #1023: development's mailbox shows an application's HTML as it was sent, so
  # it is shown sandboxed, away from the console's session. The route exists only in development,
  # so the plug is tested alone.
  use ExUnit.Case, async: true

  import Plug.Test

  alias EhosWeb.Plugs.SandboxedMailbox

  test "a message's HTML is served sandboxed, without scripts" do
    conn = SandboxedMailbox.call(conn(:get, "/dev/mailbox/abc123/html"), [])

    assert [policy] = Plug.Conn.get_resp_header(conn, "content-security-policy")
    assert policy =~ ~r/\Asandbox;/
    assert policy =~ "default-src 'none'"
    refute policy =~ "script-src"
  end

  test "the mailbox's own pages are left as they are" do
    for path <- ["/dev/mailbox", "/dev/mailbox/abc123", "/dev/dashboard/home"] do
      conn = SandboxedMailbox.call(conn(:get, path), [])
      assert Plug.Conn.get_resp_header(conn, "content-security-policy") == [], path
    end
  end
end
