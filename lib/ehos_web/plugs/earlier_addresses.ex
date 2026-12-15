defmodule EhosWeb.Plugs.EarlierAddresses do
  @moduledoc """
  Sends a browser from an earlier address of a console page to its address under its object
  (D-230), so that a bookmark or a link in a mail still opens the page.

  It runs in the endpoint, before the router, and answers only `GET`: `Plug.Head` has made a
  `HEAD` one before it, and a form that posts or a callback passes. It answers `302 Found`, which
  no browser keeps, until the new addresses have held for one release; the earlier addresses of
  the tabs Builds and Releases (D-235) for one release of their own. `new_address/2` holds the
  table, and the pages that kept their path use it too, for an earlier query that a navigation
  inside the console brings, which does not pass the endpoint.
  """

  @behaviour Plug

  use EhosWeb, :verified_routes

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(%Plug.Conn{method: "GET"} = conn, _opts) do
    conn = Plug.Conn.fetch_query_params(conn)

    # `path_info` keeps each segment percent-encoded, as the router's parameters are not; `~p`
    # encodes a segment again, so it is decoded first.
    case moved(Enum.map(conn.path_info, &URI.decode/1), conn.query_params) do
      nil ->
        conn

      to ->
        conn
        |> Phoenix.Controller.redirect(to: to)
        |> Plug.Conn.halt()
    end
  end

  def call(conn, _opts), do: conn

  # A segment `.` or `..` names no page; sent on, it would be a dot segment of the new address.
  defp moved(segments, query) do
    if Enum.any?(segments, &(&1 in [".", ".."])), do: nil, else: new_address(segments, query)
  end

  @doc """
  The address of the page that `segments`, a path split as `Plug.Conn`'s `path_info`, and `query`
  named before D-230 or D-235, with the rest of the query; or nil, for an address that is not an
  earlier one.
  """
  @spec new_address([String.t()], map()) :: String.t() | nil
  def new_address(segments, query)

  def new_address(["applications", name], query), do: application_tab(name, query)

  # D-235: the tabs Builds and Releases are one tab, Promotions. Its own addresses, which were
  # earlier addresses of Releases, never redirect again.
  def new_address(["applications", name, "builds"], query),
    do: ~p"/applications/#{name}/promotions?#{query}"

  def new_address(["applications", name, "builds", "deploy"], query),
    do: ~p"/applications/#{name}/promotions/deploy?#{query}"

  def new_address(["applications", name, "releases"], query),
    do: ~p"/applications/#{name}/promotions?#{query}"

  # `releases/deploy` was never a page: it is not sent to the page that deploys by hand.
  def new_address(["applications", name, "releases", id], query) when id != "deploy",
    do: ~p"/applications/#{name}/promotions/#{id}?#{query}"

  def new_address(["applications", name, "deployment-trusts"], query),
    do: ~p"/applications/#{name}/settings?#{query}"

  def new_address(["deploy"], %{"application" => name} = query)
      when is_binary(name) and name != "",
      do: ~p"/applications/#{name}/promotions/deploy?#{Map.delete(query, "application")}"

  def new_address(["installation"], %{"tab" => "mail"} = query),
    do: ~p"/installation/mail?#{Map.delete(query, "tab")}"

  def new_address(["environments"], query), do: ~p"/installation/environments?#{query}"

  def new_address(["environments", name], query),
    do: ~p"/installation/environments/#{name}?#{query}"

  def new_address(["templates"], query), do: ~p"/installation/templates?#{query}"
  def new_address(["templates", "new"], query), do: ~p"/installation/templates/new?#{query}"

  def new_address(["templates", name], query),
    do: ~p"/installation/templates/#{name}?#{query}"

  def new_address(["templates", name, "edit"], query),
    do: ~p"/installation/templates/#{name}/edit?#{query}"

  def new_address(["resources"], query), do: ~p"/installation/resources?#{query}"

  def new_address(["resources", name], query),
    do: ~p"/installation/resources/#{name}?#{query}"

  def new_address(["installation", "domain"], query), do: ~p"/installation/domains?#{query}"
  def new_address(["domains"], query), do: ~p"/installation/domains/applications?#{query}"

  def new_address(["assistant-clients"], query),
    do: ~p"/installation/assistant-clients?#{query}"

  def new_address(["logs"], query), do: ~p"/installation/logs?#{query}"
  def new_address(["audit"], query), do: ~p"/installation/audit?#{query}"
  def new_address(["me"], query), do: ~p"/account/roles?#{query}"

  def new_address(["people", "settings"], %{"tab" => "sign-ins"} = query),
    do: ~p"/account/sign-ins?#{Map.delete(query, "tab")}"

  def new_address(["people", "settings"], query), do: ~p"/account/profile?#{query}"

  def new_address(["people", "settings", "confirm-email", token], query),
    do: ~p"/account/profile/confirm-email/#{token}?#{query}"

  def new_address(["system", "settings"], query), do: ~p"/account/profile/theme?#{query}"
  def new_address(["github-accounts"], query), do: ~p"/account/profile/github?#{query}"
  def new_address(["me", "assistants"], query), do: ~p"/account/assistants?#{query}"
  def new_address(["credentials"], query), do: ~p"/account/credentials?#{query}"
  def new_address(["me", "sessions"], query), do: ~p"/account/data-sessions?#{query}"
  def new_address(["me", "activity"], query), do: ~p"/account/activity?#{query}"
  def new_address(_segments, _query), do: nil

  # `/applications/:name` is still the Overview: only a query that chose another tab moved. An
  # environment opens its page, unless it chose the environment of the secrets.
  defp application_tab(name, %{"environment" => environment} = query)
       when is_binary(environment) do
    case query do
      %{"tab" => "secrets"} -> ~p"/applications/#{name}/secrets?#{Map.delete(query, "tab")}"
      %{"set" => "secret"} -> ~p"/applications/#{name}/secrets?#{query}"
      _page -> ~p"/applications/#{name}/environments/#{environment}?#{rest(query)}"
    end
  end

  defp application_tab(name, %{"tab" => tab} = query),
    do: tab_address(name, tab, Map.delete(query, "tab"))

  defp application_tab(_name, _query), do: nil

  defp tab_address(name, "builds", query), do: ~p"/applications/#{name}/promotions?#{query}"

  defp tab_address(name, "environments", query),
    do: ~p"/applications/#{name}/environments?#{query}"

  defp tab_address(name, "template-defaults", query),
    do: ~p"/applications/#{name}/previews?#{query}"

  defp tab_address(name, "roles", query), do: ~p"/applications/#{name}/access?#{query}"
  defp tab_address(name, "secrets", query), do: ~p"/applications/#{name}/secrets?#{query}"
  defp tab_address(_name, _tab, _query), do: nil

  defp rest(query), do: Map.drop(query, ["tab", "environment"])
end
