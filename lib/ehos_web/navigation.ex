defmodule EhosWeb.Navigation do
  @moduledoc """
  Builds the console's navigation: the pages the signed-in person may open, assigned once per
  mount as `@navigation` and rendered by `EhosWeb.Layouts.app/1`.

  A link is shown when its page would let the person in: the capability a page names through
  `EhosWeb.Authorize` is checked here at the same scope, with `EhosWeb.Authorize.permits?/2`, so
  the navigation and the page cannot disagree. A page about one application is reached from its list, not from here.

  The link to the page being viewed is marked `active?`, on every navigation within the session,
  so the sidebar shows where the person is (D-42).
  """

  use EhosWeb, :verified_routes

  @typedoc """
  One link: its DOM id, its label, where it goes, its icon, the sidebar section it is listed under
  (`nil` for the unlabelled group at the top), whether the pages under its path are its own
  (`/applications/NAME` is, `/people/settings` is not), and whether it leads to the page being
  viewed.
  """
  @type link :: %{
          id: String.t(),
          label: String.t(),
          to: String.t(),
          icon: String.t(),
          section: String.t() | nil,
          nested?: boolean(),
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
    # D-131: someone who may not open the console is shown none of it.
    if Ehos.Authority.console?(person), do: console_links(person), else: []
  end

  defp console_links(person) do
    # Each check asked once, as several pages can name the same one (D-82's platform pages do).
    permitted =
      pages()
      |> Enum.reject(fn {page, _link} -> page == :signed_in end)
      |> Enum.map(fn {page, _link} -> page.__authorize__() end)
      |> Enum.uniq()
      |> Map.new(&{&1, EhosWeb.Authorize.permits?(person, &1)})

    for {page, link} <- pages(),
        page == :signed_in or Map.fetch!(permitted, page.__authorize__()),
        do: Map.merge(%{section: nil, nested?: false, active?: false}, link)
  end

  @doc """
  Marks the link to `path` as active, and no other. A path under a link's own is that link's page
  only when the link says its pages are nested: `/applications/x` is Applications' page, and a
  person's own `/people/settings` is not People's.
  """
  @spec mark_active([link()], String.t()) :: [link()]
  def mark_active(links, path) do
    for link <- links do
      under? = link.nested? and String.starts_with?(path, link.to <> "/")
      %{link | active?: path == link.to or under?}
    end
  end

  defp pages do
    [
      # D-82, D-90: first, for those who run the platform: which EHOS runs where, and what it uses.
      {EhosWeb.InstallationLive,
       %{
         id: "nav-installation",
         label: "Installation",
         to: ~p"/installation",
         icon: "hero-cpu-chip"
       }},
      {EhosWeb.PeopleLive,
       %{id: "nav-people", label: "People", to: ~p"/people", icon: "hero-users"}},
      {EhosWeb.ApplicationsLive,
       %{
         id: "nav-applications",
         label: "Applications",
         to: ~p"/applications",
         icon: "hero-squares-2x2",
         nested?: true
       }},
      {EhosWeb.DeployLive,
       %{id: "nav-deploy", label: "Deploy", to: ~p"/deploy", icon: "hero-rocket-launch"}},
      # D-105: what waits for a process owner's approval, who may hold nothing else. Named for
      # what it holds: the promotions themselves are on each application's page (#1095).
      {EhosWeb.WaitingPromotionsLive,
       %{
         id: "nav-approvals",
         label: "Approvals",
         to: ~p"/promotions",
         icon: "hero-arrow-up-circle"
       }},
      # D-82: they see its environments too; creating one needs more.
      {EhosWeb.EnvironmentsLive,
       %{
         id: "nav-environments",
         label: "Environments",
         to: ~p"/environments",
         icon: "hero-server-stack",
         nested?: true
       }},
      # D-123 (#1079): an environment's applications as one system, for whoever may see one there.
      {EhosWeb.LandscapeLive,
       %{id: "nav-landscape", label: "Landscape", to: ~p"/landscape", icon: "hero-share"}},
      # D-98: and the templates ephemeral environments are made from; changing them needs more.
      {EhosWeb.TemplatesLive,
       %{
         id: "nav-templates",
         label: "Environment templates",
         to: ~p"/templates",
         icon: "hero-document-duplicate",
         nested?: true
       }},
      # D-82: and its resources; classifying and binding need ehos.resource.manage.
      {EhosWeb.ResourcesLive,
       %{
         id: "nav-resources",
         label: "Resources",
         to: ~p"/resources",
         icon: "hero-circle-stack"
       }},
      {EhosWeb.BindingsLive,
       %{id: "nav-bindings", label: "Role bindings", to: ~p"/bindings", icon: "hero-link"}},
      {EhosWeb.AuditLive,
       %{id: "nav-audit", label: "Audit record", to: ~p"/audit", icon: "hero-document-text"}},
      # D-93: EHOS's own logs, for whoever reads them at the whole platform. An application's
      # are reached from its page.
      {EhosWeb.PlatformLogsLive,
       %{id: "nav-logs", label: "Logs", to: ~p"/logs", icon: "hero-queue-list"}},
      # A person's own roles, and their own credentials, need no capability.
      {:signed_in,
       %{
         id: "nav-my-roles",
         label: "My roles",
         to: ~p"/me",
         icon: "hero-identification",
         section: "Your access"
       }},
      {:signed_in,
       %{
         id: "nav-credentials",
         label: "Credentials",
         to: ~p"/credentials",
         icon: "hero-key",
         section: "Your access"
       }},
      # D-110: the GitHub accounts one's pipelines deploy as, and for a people manager the claims
      # waiting; anyone signed in sees their own (#1094).
      {:signed_in,
       %{
         id: "nav-github-accounts",
         label: "GitHub accounts",
         to: ~p"/github-accounts",
         icon: "hero-code-bracket",
         section: "Your access"
       }},
      # D-82: what was done in one's own name needs no capability.
      {:signed_in,
       %{
         id: "nav-my-activity",
         label: "My activity",
         to: ~p"/me/activity",
         icon: "hero-clock",
         section: "Your access"
       }},
      # D-214: how to connect an AI assistant, and one's own sign-ins from them.
      {:signed_in,
       %{
         id: "nav-my-assistants",
         label: "AI assistants",
         to: ~p"/me/assistants",
         icon: "hero-sparkles",
         section: "Your access"
       }},
      # D-116: one's own data sessions, which anyone signed in may see and end.
      {:signed_in,
       %{
         id: "nav-my-data-sessions",
         label: "My data sessions",
         to: ~p"/me/sessions",
         icon: "hero-circle-stack",
         section: "Your access"
       }},
      # Checking a file decides nothing, so anyone signed in may (D-51).
      {:signed_in,
       %{
         id: "nav-ehos-yaml",
         label: "Check ehos.yaml",
         to: ~p"/ehos-yaml",
         icon: "hero-clipboard-document-check",
         section: "Tools"
       }}
    ]
  end
end
