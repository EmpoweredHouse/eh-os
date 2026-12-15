defmodule EhosWeb.Plugs.EarlierAddressesTest do
  # Each earlier address of a console page sends the browser to its address under its object
  # (D-230), before the router, so a bookmark or a link in a mail still opens the page.
  use EhosWeb.ConnCase, async: true

  @moduletag evidence: "D-230"

  # An earlier path alone, and its new address.
  @paths [
    # D-235: the tabs Builds and Releases, one tab Promotions; each answers 302 for one release of
    # its own, whatever release the change to 301 is in.
    {"/applications/ledger/builds", "/applications/ledger/promotions"},
    {"/applications/ledger/builds/deploy", "/applications/ledger/promotions/deploy"},
    {"/applications/ledger/releases", "/applications/ledger/promotions"},
    {"/applications/ledger/releases/42", "/applications/ledger/promotions/42"},
    {"/applications/ledger/deployment-trusts", "/applications/ledger/settings"},
    {"/environments", "/installation/environments"},
    {"/environments/staging", "/installation/environments/staging"},
    {"/templates", "/installation/templates"},
    {"/templates/new", "/installation/templates/new"},
    {"/templates/web", "/installation/templates/web"},
    {"/templates/web/edit", "/installation/templates/web/edit"},
    {"/resources", "/installation/resources"},
    {"/resources/db", "/installation/resources/db"},
    {"/installation/domain", "/installation/domains"},
    {"/domains", "/installation/domains/applications"},
    {"/assistant-clients", "/installation/assistant-clients"},
    {"/logs", "/installation/logs"},
    {"/audit", "/installation/audit"},
    {"/me", "/account/roles"},
    {"/people/settings", "/account/profile"},
    {"/people/settings/confirm-email/abc", "/account/profile/confirm-email/abc"},
    {"/system/settings", "/account/profile/theme"},
    {"/github-accounts", "/account/profile/github"},
    {"/me/assistants", "/account/assistants"},
    {"/credentials", "/account/credentials"},
    {"/me/sessions", "/account/data-sessions"},
    {"/me/activity", "/account/activity"}
  ]

  # An earlier address that a query names, and its new address.
  @queries [
    {"/applications/ledger?tab=builds", "/applications/ledger/promotions"},
    {"/applications/ledger?tab=builds&ref=main", "/applications/ledger/promotions?ref=main"},
    {"/deploy?application=ledger", "/applications/ledger/promotions/deploy"},
    {"/deploy?application=ledger&build=7", "/applications/ledger/promotions/deploy?build=7"},
    {"/applications/ledger?tab=environments", "/applications/ledger/environments"},
    {"/applications/ledger?environment=staging", "/applications/ledger/environments/staging"},
    {"/applications/ledger?tab=environments&environment=staging",
     "/applications/ledger/environments/staging"},
    {"/applications/ledger?tab=template-defaults", "/applications/ledger/previews"},
    {"/applications/ledger?tab=roles", "/applications/ledger/access"},
    {"/applications/ledger?tab=secrets", "/applications/ledger/secrets"},
    {"/applications/ledger?tab=secrets&environment=staging",
     "/applications/ledger/secrets?environment=staging"},
    {"/applications/ledger?set=secret&environment=staging",
     "/applications/ledger/secrets?environment=staging&set=secret"},
    {"/installation?tab=mail", "/installation/mail"},
    {"/people/settings?tab=sign-ins", "/account/sign-ins"}
  ]

  test "an earlier path sends the browser to its new address, with the query it had", %{
    conn: conn
  } do
    for {earlier, new} <- @paths do
      assert_moved(conn, earlier, new)
      assert_moved(conn, earlier <> "?from=mail", new <> "?from=mail")
    end
  end

  test "an earlier address that a query names sends the browser on with that query", %{conn: conn} do
    for {earlier, new} <- @queries, do: assert_moved(conn, earlier, new)
  end

  test "a kept path is not sent on without the query that named an earlier address", %{conn: conn} do
    for path <- ~w(/deploy /deploy?application= /applications/ledger /installation
                   /applications/%2E%2E?tab=builds /templates/./edit),
        do: refute_moved(get(conn, path))
  end

  # D-235: `releases/deploy` was never a page, so it does not become the page that deploys by hand.
  test "an address of Releases that was never a page is not sent on", %{conn: conn} do
    refute_moved(get(conn, "/applications/ledger/releases/deploy"))
  end

  test "a value that names another host stays a segment of the console's address", %{conn: conn} do
    for {earlier, new} <- [
          {"/applications/%2F%2Fevil.com?tab=builds", "/applications/%2F%2Fevil.com/promotions"},
          {"/deploy?application=%2F%2Fevil.com",
           "/applications/%2F%2Fevil.com/promotions/deploy"},
          {"/deploy?application=%5Cevil.com", "/applications/%5Cevil.com/promotions/deploy"},
          {"/applications/ledger?environment=https%3A%2F%2Fevil.com",
           "/applications/ledger/environments/https%3A%2F%2Fevil.com"},
          {"/me?next=%0D%0ALocation:%20https://evil.com",
           "/account/roles?next=%0D%0ALocation%3A+https%3A%2F%2Fevil.com"}
        ],
        do: assert_moved(conn, earlier, new)
  end

  # D-235: the addresses of the tab Promotions were earlier addresses of Releases until it; a
  # browser that kept a 301 for them would loop, so they never redirect.
  test "the addresses of the tab Promotions are not sent on", %{conn: conn} do
    for path <-
          ~w(/applications/ledger/promotions /applications/ledger/promotions/42
                   /applications/ledger/promotions/deploy /applications/ledger/promotions?ref=main),
        do: refute_moved(get(conn, path))
  end

  test "a HEAD is sent on, and a POST and GitHub's callback pass to the router", %{conn: conn} do
    assert_moved(conn, "/audit", "/installation/audit", &head/2)
    refute_moved(post(conn, "/github-accounts/link"))
    refute_moved(get(conn, "/github-accounts/callback"))
  end

  test "no live route of the router answers at an earlier path" do
    for {earlier, _new} <- @paths do
      assert Phoenix.Router.route_info(EhosWeb.Router, "GET", earlier, "localhost") == :error,
             "the router has a page at #{earlier}, an earlier address"
    end
  end

  # A page that answers itself, or the router's redirect to sign in: no new address of the plug.
  defp refute_moved(conn) do
    location = Plug.Conn.get_resp_header(conn, "location")

    refute Enum.any?(
             location,
             &String.match?(&1, ~r"^/(applications/[^/]*/|installation/|account/)")
           ),
           "#{conn.request_path} was sent to #{inspect(location)}"
  end

  defp assert_moved(conn, earlier, new, request \\ &get/2) do
    conn = request.(conn, earlier)
    assert conn.status == 302, "#{earlier} answered #{conn.status}"
    assert redirected_to(conn) == new
  end
end
