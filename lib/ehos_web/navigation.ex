defmodule EhosWeb.Navigation do
  @moduledoc """
  Builds the console's menu: the links the signed-in person may follow, assigned once per mount as
  `@navigation` and rendered by `EhosWeb.Layouts.app/1` (D-223).

  The menu has at most 4 links: Home, Applications, People and Installation. A link shows when its
  page would let the person in: the capability a page names through `EhosWeb.Authorize` is checked
  here at the same scope, so the menu and the page cannot disagree. Installation shows when the
  person may open one of its tabs (`EhosWeb.Objects`), and leads to the first of them.

  A page whose place in an object the console does not have yet goes under them, in the group
  More, with the capability of its page; no page is there now, and the menu then draws no More.
  The tabs of the account follow: the account box's menu opens the first of them, and is marked
  on each of them.

  The link of the page being viewed is marked `active?`, on every navigation within the session:
  each link names the addresses that belong to it (D-42).

  One link is a notice, which the layout shows as a banner above each page but its own: while the
  installation waits for its registration (`Ehos.Licensing.registration_due?/0`), it leads whoever
  may open the License page there.
  """

  use EhosWeb, :verified_routes

  alias Ehos.Authority
  alias Ehos.Licensing
  alias EhosWeb.Authorize
  alias EhosWeb.Objects

  @typedoc """
  One link: its DOM id, its label, where it goes, its icon, its group, the addresses it owns, each
  `:exact` or `:nested` (its pages under it too), and whether it leads to the page being viewed.
  The groups are `:main` for the 4 links, `:more` for the pages that wait for their place,
  `:account` for the tabs of the account, which the account box opens, and `:notice` for a banner
  that leads to a page where the person has something to do.
  """
  @type link :: %{
          id: String.t(),
          label: String.t(),
          to: String.t(),
          icon: String.t() | nil,
          group: :main | :more | :account | :notice,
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
  The links `person` may follow, in the order they are shown: the menu's, then the tabs of the
  account, the first of which the account box opens.
  Someone who may not open the console is shown only the settings of their account (D-131).
  """
  @spec links(Ehos.Accounts.Person.t() | nil) :: [link()]
  def links(person), do: links(person, Authority.held(person))

  @doc "The links of `links/1`, for a `person` who holds `held` (`Ehos.Authority.held/1`)."
  @spec links(Ehos.Accounts.Person.t() | nil, Authority.held()) :: [link()]
  def links(nil, _held), do: []

  def links(person, held) do
    if Authorize.console?(held),
      do: console_links(person, held) ++ account_links(person, held) ++ notices(held),
      else: account_links(person, held)
  end

  # The banner is shown to whoever the License page would let in, so it never leads to a refusal.
  defp notices(held) do
    if Authorize.permits?(held, EhosWeb.LicenseLive.__authorize__()) and
         Licensing.registration_due?(),
       do: [
         %{
           id: "registration-notice",
           label:
             "This installation is not registered. Register it to get its Community license.",
           to: ~p"/installation/license",
           icon: "hero-exclamation-triangle",
           group: :notice,
           owns: [{"/installation/license", :exact}],
           active?: false
         }
       ],
       else: []
  end

  # The tabs of the account; each of its pages is a part of one of them.
  defp account_links(person, held) do
    for tab <- Objects.tabs(:account, person, held),
        do: link("account-#{tab.id}", tab.label, tab.to, :account, tab.paths)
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
  and a person's own `/account/profile` is not People's.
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

    main ++ installation(person, held) ++ more
  end

  # Installation leads to the first of its tabs the person may open, and owns the pages of each
  # tab they may open, with the pages under them, such as one environment (D-223).
  defp installation(person, held) do
    case Objects.tabs(:installation, person, held) do
      [] ->
        []

      [first | _others] = tabs ->
        [
          %{
            id: "nav-installation",
            label: "Installation",
            to: first.to,
            icon: "hero-cpu-chip",
            group: :main,
            owns: for(tab <- tabs, path <- tab.paths, uniq: true, do: {path, :nested}),
            active?: false
          }
        ]
    end
  end

  defp pages do
    [
      {
        :signed_in,
        # Home holds what waits for the person, whose page in full is /promotions (D-223).
        %{
          id: "nav-home",
          label: "Home",
          to: ~p"/",
          icon: "hero-home",
          owns: [{"/", :exact}, {"/promotions", :exact}]
        }
      },
      {EhosWeb.ApplicationsLive,
       %{
         id: "nav-applications",
         label: "Applications",
         to: ~p"/applications",
         icon: "hero-squares-2x2",
         # The check of an ehos.yaml is linked from Home and from "Register an application" (D-223).
         owns: [{"/applications", :nested}, {"/ehos-yaml", :exact}]
       }},
      {EhosWeb.PeopleLive,
       %{
         id: "nav-people",
         label: "People",
         to: ~p"/people",
         icon: "hero-users",
         owns: [{"/people", :exact}]
       }}
    ]
  end
end
