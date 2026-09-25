defmodule EhosWeb.Navigation do
  @moduledoc """
  The console's navigation: the pages the signed-in person may open, assigned once per mount as
  `@navigation` and rendered by `EhosWeb.Layouts.app/1`.

  A link is shown when its page would let the person in: the capability a page names through
  `EhosWeb.Authorize` is checked here at the same scope, with `EhosWeb.Authorize.permits?/2`, so
  the navigation and the page cannot disagree. A page about one application is reached from its list, not from here.
  """

  use EhosWeb, :verified_routes

  @typedoc "One link: its DOM id, its label and where it goes."
  @type link :: %{id: String.t(), label: String.t(), to: String.t()}

  @doc false
  @spec on_mount(:default, map() | :not_mounted_at_router, map(), Phoenix.LiveView.Socket.t()) ::
          {:cont, Phoenix.LiveView.Socket.t()}
  def on_mount(:default, _params, _session, socket) do
    person =
      case socket.assigns do
        %{current_scope: %{person: person}} -> person
        _ -> nil
      end

    {:cont, Phoenix.Component.assign(socket, :navigation, links(person))}
  end

  @doc "The links `person` may follow, in the order they are shown."
  @spec links(Ehos.Accounts.Person.t() | nil) :: [link()]
  def links(nil), do: []

  def links(person) do
    for {id, label, to, page} <- pages(),
        page == :signed_in or EhosWeb.Authorize.permits?(person, page.__authorize__()),
        do: %{id: id, label: label, to: to}
  end

  defp pages do
    [
      {"nav-people", "People", ~p"/people", EhosWeb.PeopleLive},
      {"nav-applications", "Applications", ~p"/applications", EhosWeb.ApplicationsLive},
      {"nav-bindings", "Bindings", ~p"/bindings", EhosWeb.BindingsLive},
      {"nav-audit", "Audit", ~p"/audit", EhosWeb.AuditLive},
      # A person's own roles, and their own credentials, need no capability.
      {"nav-my-roles", "My roles", ~p"/me", :signed_in},
      {"nav-credentials", "Credentials", ~p"/credentials", :signed_in}
    ]
  end
end
