defmodule EhosWeb.Navigation do
  @moduledoc """
  Builds the console's menu: the links the signed-in person may follow, assigned once per mount as
  `@navigation` and rendered by `EhosWeb.Layouts.app/1` (D-223).

  The menu has at most 4 links: Home, Applications, People and Installation. A link shows when its
  page would let the person in: the capability a page names through `EhosWeb.Authorize` is checked
  here at the same scope, so the menu and the page cannot disagree. Installation shows when the
  person may open one of its tabs (`EhosWeb.Objects`), and leads to the first of them.

  Under them, in a group of their own, are the pages whose place in an object the console does not
  have yet, each with the capability of its page, and the installation's other tabs. They leave
  the menu as their object takes them. The links of the account box's menu follow.

  The link of the page being viewed is marked `active?`, on every navigation within the session:
  each link names the addresses that belong to it (D-42).
  """

  use EhosWeb, :verified_routes

  alias Ehos.Authority
  alias EhosWeb.Authorize
  alias EhosWeb.Objects

  @installation_icons %{
    "overview" => "hero-cpu-chip",
    "environments" => "hero-server-stack",
    "templates" => "hero-document-duplicate",
    "resources" => "hero-circle-stack",
    "domains" => "hero-globe-alt",
    "assistant-clients" => "hero-sparkles",
    "logs" => "hero-queue-list",
    "audit" => "hero-document-text"
  }

  @typedoc """
  One link: its DOM id, its label, where it goes, its icon, its group, the addresses it owns, each
  `:exact` or `:nested` (its pages under it too), and whether it leads to the page being viewed.
  The groups are `:main` for the 4 links, `:more` for the pages that wait for their place, and
  `:account` and `:account_more` for the menu of the account box.
  """
  @type link :: %{
          id: String.t(),
          label: String.t(),
          to: String.t(),
          icon: String.t() | nil,
          group: :main | :more | :account | :account_more,
          owns: [{String.t(), :exact | :nested}],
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

    {held, socket} = Authorize.held(socket)

    {:cont,
     socket
     |> Phoenix.Component.assign(:navigation, links(person, held))
     |> Phoenix.LiveView.attach_hook(:active_link, :handle_params, fn _params, uri, socket ->
       path = URI.parse(uri).path
       {:cont, Phoenix.Component.update(socket, :navigation, &mark_active(&1, path))}
     end)}
  end

  @doc """
  The links `person` may follow, in the order they are shown: the menu's, then the account box's.
  Someone who may not open the console is shown only the settings of their account (D-131).
  """
  @spec links(Ehos.Accounts.Person.t() | nil) :: [link()]
  def links(person), do: links(person, Authority.held(person))

  @doc "The links of `links/1`, for a `person` who holds `held` (`Ehos.Authority.held/1`)."
  @spec links(Ehos.Accounts.Person.t() | nil, Authority.held()) :: [link()]
  def links(nil, _held), do: []

  def links(person, held) do
    if Authorize.console?(held),
      do: console_links(person, held) ++ account_links(person, held, true),
      else: account_links(person, held, false)
  end

  # The tabs of the account, then GitHub accounts, which a person who may open the console reaches
  # from the account box until Account › Profile holds its row.
  defp account_links(person, held, console?) do
    tabs =
      for tab <- Objects.tabs(:account, person, held),
          do: link("account-#{tab.id}", tab.label, tab.to, :account, tab.paths)

    github =
      link(
        "account-github-accounts",
        "GitHub accounts",
        ~p"/github-accounts",
        :account_more,
        [~p"/github-accounts"]
      )

    if console?, do: tabs ++ [github], else: tabs
  end

  # An account link owns the addresses of its tab's parts, unless it points at a part of a page
  # that another link owns, as Sign-ins does on the page of Profile.
  defp link(id, label, to, group, paths),
    do: %{
      id: id,
      label: label,
      to: to,
      icon: nil,
      group: group,
      owns: owns(to, paths),
      active?: false
    }

  defp owns(to, paths) do
    if String.contains?(to, ["#", "?"]), do: [], else: for(path <- paths, do: {path, :exact})
  end

  @doc """
  Marks the link that owns `path` as active, and no other: the link of an address it owns
  `:exact`, or of one under an address it owns `:nested`. `/applications/x` is Applications',
  and a person's own `/people/settings` is not People's.
  """
  @spec mark_active([link()], String.t()) :: [link()]
  def mark_active(links, path) do
    for link <- links, do: %{link | active?: Enum.any?(link.owns, &owns?(&1, path))}
  end

  defp owns?({path, _how}, path), do: true
  defp owns?({owned, :nested}, path), do: String.starts_with?(path, owned <> "/")
  defp owns?({_owned, :exact}, _path), do: false

  defp console_links(person, held) do
    # Each check asked once, as several pages can name the same one (D-82's platform pages do).
    permitted =
      for {page, _link} <- pages(),
          page != :signed_in,
          uniq: true,
          into: %{},
          do: {page.__authorize__(), Authorize.permits?(held, page.__authorize__())}

    {main, more} =
      pages()
      |> Enum.filter(fn {page, _link} ->
        page == :signed_in or Map.fetch!(permitted, page.__authorize__())
      end)
      |> Enum.map(fn {_page, link} -> Map.merge(%{group: :main, active?: false}, link) end)
      |> Enum.split_with(&(&1.group == :main))

    {installation, installation_tabs} = installation(person, held)
    main ++ installation ++ more ++ installation_tabs
  end

  # Installation leads to the first of its tabs the person may open. Its other tabs wait under
  # "More" until the installation's pages draw its row of tabs (D-223).
  defp installation(person, held) do
    case Objects.tabs(:installation, person, held) do
      [] ->
        {[], []}

      [first | others] ->
        {[installation_link(first)],
         for(tab <- others, tab.id != "mail", do: installation_tab(tab))}
    end
  end

  defp installation_link(tab) do
    %{
      id: "nav-installation",
      label: "Installation",
      to: hd(tab.paths),
      icon: "hero-cpu-chip",
      group: :main,
      owns: for(path <- tab.paths, do: {path, :exact}),
      active?: false
    }
  end

  defp installation_tab(tab) do
    %{
      id: "nav-installation-#{tab.id}",
      label: tab.label,
      to: tab.to,
      icon: Map.get(@installation_icons, tab.id, "hero-cpu-chip"),
      group: :more,
      owns: for(path <- tab.paths, do: {path, :nested}),
      active?: false
    }
  end

  defp pages do
    [
      {:signed_in,
       %{id: "nav-home", label: "Home", to: ~p"/", icon: "hero-home", owns: [{"/", :exact}]}},
      {EhosWeb.ApplicationsLive,
       %{
         id: "nav-applications",
         label: "Applications",
         to: ~p"/applications",
         icon: "hero-squares-2x2",
         owns: [{"/applications", :nested}]
       }},
      {EhosWeb.PeopleLive,
       %{
         id: "nav-people",
         label: "People",
         to: ~p"/people",
         icon: "hero-users",
         owns: [{"/people", :exact}]
       }},
      # The pages whose place in an object comes later (D-223): Deploy and Role bindings go to an
      # application's tabs, Approvals to Home, the check of an ehos.yaml to Applications, and the
      # map of production to the page of an environment.
      {EhosWeb.DeployLive,
       %{
         id: "nav-deploy",
         label: "Deploy",
         to: ~p"/deploy",
         icon: "hero-rocket-launch",
         group: :more,
         owns: [{"/deploy", :exact}]
       }},
      # D-105: what waits for a process owner's approval, who may hold nothing else.
      {EhosWeb.WaitingPromotionsLive,
       %{
         id: "nav-approvals",
         label: "Approvals",
         to: ~p"/promotions",
         icon: "hero-arrow-up-circle",
         group: :more,
         owns: [{"/promotions", :exact}]
       }},
      {EhosWeb.LandscapeLive,
       %{
         id: "nav-landscape",
         label: "Landscape",
         to: ~p"/landscape",
         icon: "hero-share",
         group: :more,
         owns: [{"/landscape", :exact}]
       }},
      {EhosWeb.BindingsLive,
       %{
         id: "nav-bindings",
         label: "Role bindings",
         to: ~p"/bindings",
         icon: "hero-link",
         group: :more,
         owns: [{"/bindings", :nested}]
       }},
      # Checking a file decides nothing, so anyone signed in may (D-51).
      {:signed_in,
       %{
         id: "nav-ehos-yaml",
         label: "Check ehos.yaml",
         to: ~p"/ehos-yaml",
         icon: "hero-clipboard-document-check",
         group: :more,
         owns: [{"/ehos-yaml", :exact}]
       }}
    ]
  end
end
