defmodule EhosWeb.Navigation do
  @moduledoc """
  The console's navigation: the pages the signed-in person may open, assigned once per mount as
  `@navigation` and rendered by `EhosWeb.Layouts.app/1`.

  A link is shown when its page would let the person in: the capability a page names through
  `EhosWeb.Authorize` is checked here at the same scope, with `EhosWeb.Authorize.permits?/2`, so
  the navigation and the page cannot disagree. A page about one application is reached from its list, not from here.

  The link to the page being viewed is marked `active?`, on every navigation within the session,
  so the sidebar shows where the person is (D-42).
  """

  use EhosWeb, :verified_routes

  @typedoc """
  One link: its DOM id, its label, where it goes, its icon, the sidebar section it is listed under
  (`nil` for the unlabelled group at the top), and whether it leads to the page being viewed.
  """
  @type link :: %{
          id: String.t(),
          label: String.t(),
          to: String.t(),
          icon: String.t(),
          section: String.t() | nil,
          active?: boolean()
        }

  @doc false
  @spec on_mount(:default, map() | :not_mounted_at_router, map(), Phoenix.LiveView.Socket.t()) ::
          {:cont, Phoenix.LiveView.Socket.t()}
  def on_mount(:default, _params, _session, socket) do
    person =
      case socket.assigns do
        %{current_scope: %{person: person}} -> person
        _ -> nil
      end

    {:cont,
     socket
     |> Phoenix.Component.assign(:navigation, links(person))
     |> Phoenix.LiveView.attach_hook(:active_link, :handle_params, fn _params, uri, socket ->
       path = URI.parse(uri).path
       {:cont, Phoenix.Component.update(socket, :navigation, &mark_active(&1, path))}
     end)}
  end

  @doc "The links `person` may follow, in the order they are shown."
  @spec links(Ehos.Accounts.Person.t() | nil) :: [link()]
  def links(nil), do: []

  def links(person) do
    for {id, label, to, page, icon, section} <- pages(),
        page == :signed_in or EhosWeb.Authorize.permits?(person, page.__authorize__()),
        do: %{id: id, label: label, to: to, icon: icon, section: section, active?: false}
  end

  @doc """
  Marks the link to `path`, or to the page `path` is under, as active, and no other. `/applications/x`
  is under `/applications`.
  """
  @spec mark_active([link()], String.t()) :: [link()]
  def mark_active(links, path) do
    for link <- links,
        do: %{link | active?: path == link.to or String.starts_with?(path, link.to <> "/")}
  end

  defp pages do
    [
      {"nav-people", "People", ~p"/people", EhosWeb.PeopleLive, "hero-users", nil},
      {"nav-applications", "Applications", ~p"/applications", EhosWeb.ApplicationsLive,
       "hero-squares-2x2", nil},
      {"nav-bindings", "Bindings", ~p"/bindings", EhosWeb.BindingsLive, "hero-link", nil},
      {"nav-audit", "Audit", ~p"/audit", EhosWeb.AuditLive, "hero-document-text", nil},
      # A person's own roles, and their own credentials, need no capability.
      {"nav-my-roles", "My roles", ~p"/me", :signed_in, "hero-identification", "Your access"},
      {"nav-credentials", "Credentials", ~p"/credentials", :signed_in, "hero-key", "Your access"}
    ]
  end
end
