defmodule EhosWeb.Objects do
  @moduledoc """
  The console's three objects, the application, the installation and the account, and the tabs
  each shows to a person (D-223).

  A tab is made of parts: the pages of today that show its content. Each part is a page whose
  `EhosWeb.Authorize` check is asked as the page asks it, a capability with its scope, or
  `:signed_in`. A tab shows when one of its parts lets the person in, and links to the first such
  part, so each part keeps the capability of the page it came from (D-82). The page that draws a
  tab shows each part only to a person whom that part lets in.
  """

  use EhosWeb, :verified_routes

  alias Ehos.Accounts.Person
  alias Ehos.Applications.Application
  alias EhosWeb.Authorize

  @typedoc "One tab: its id, its label, and where it leads for this person."
  @type tab :: %{id: String.t(), label: String.t(), to: String.t()}

  @typedoc """
  What lets a person into a part: a page, by its `EhosWeb.Authorize` check; a capability with its
  scope, for a part a page shows to fewer people than it lets in; or `:signed_in`.
  """
  @type check :: module() | Authorize.check() | :signed_in

  @doc """
  The tabs of the installation or of the account that `person` may open, in their order.
  """
  @spec tabs(:installation | :account, Person.t() | nil) :: [tab()]
  def tabs(object, person) when object in [:installation, :account],
    do: visible(definitions(object), person, nil)

  @doc "The tabs of `application` that `person` may open, in their order."
  @spec tabs(:application, Person.t() | nil, Application.t()) :: [tab()]
  def tabs(:application, person, %Application{} = application),
    do: visible(definitions(:application, application), person, application)

  @doc """
  The capabilities that let a person into one tab of an application at least, checked in the
  application: the check of the page of the application as a whole.
  """
  @spec application_capabilities() :: [String.t()]
  def application_capabilities do
    for {_id, _label, parts} <- definitions(:application, %Application{name: "_"}),
        {check, _to} <- parts,
        {capability, :within_application} <- [authorize(check)],
        capability <- List.wrap(capability),
        uniq: true,
        do: capability
  end

  @doc "The capabilities of the pages behind the tabs of the installation: for a refusal's record."
  @spec installation_capabilities() :: [String.t()]
  def installation_capabilities do
    for {_id, _label, parts} <- definitions(:installation),
        {check, _to} <- parts,
        {capability, _scope} <- [authorize(check)],
        capability <- List.wrap(capability),
        uniq: true,
        do: capability
  end

  defp definitions(:installation) do
    [
      {"overview", "Overview", [{EhosWeb.InstallationLive, ~p"/installation"}]},
      {"environments", "Environments", [{EhosWeb.EnvironmentsLive, ~p"/environments"}]},
      {"templates", "Templates", [{EhosWeb.TemplatesLive, ~p"/templates"}]},
      {"resources", "Resources", [{EhosWeb.ResourcesLive, ~p"/resources"}]},
      # The records of the installation, and the domains of every application, for a domain
      # manager only: an application's administrator sees their own on the application.
      {"domains", "Domains",
       [
         {EhosWeb.InstallationDomainLive, ~p"/installation/domain"},
         {EhosWeb.DomainsLive, ~p"/domains"}
       ]},
      {"assistant-clients", "AI assistant clients",
       [{EhosWeb.AssistantClientsLive, ~p"/assistant-clients"}]},
      {"mail", "Mail", [{EhosWeb.InstallationLive, ~p"/installation" <> "#mail-requests"}]},
      {"logs", "Logs", [{EhosWeb.PlatformLogsLive, ~p"/logs"}]},
      {"audit", "Audit", [{EhosWeb.AuditLive, ~p"/audit"}]}
    ]
  end

  defp definitions(:account) do
    [
      {"roles", "Roles", [{:signed_in, ~p"/me"}]},
      {"profile", "Profile", [{:signed_in, ~p"/people/settings"}]},
      {"sign-ins", "Sign-ins", [{:signed_in, ~p"/people/settings" <> "#terminals"}]},
      {"assistants", "AI assistants", [{:signed_in, ~p"/me/assistants"}]},
      {"credentials", "Credentials", [{:signed_in, ~p"/credentials"}]},
      {"data-sessions", "Data sessions", [{:signed_in, ~p"/me/sessions"}]},
      {"activity", "Activity", [{:signed_in, ~p"/me/activity"}]}
    ]
  end

  # The tabs of an application link to the pages of today, most of them a tab of
  # `EhosWeb.ApplicationLive`; the page shows each part to whom it lets in.
  defp definitions(:application, %Application{name: name}) do
    page = ~p"/applications/#{name}"

    [
      {"overview", "Overview", [{EhosWeb.ApplicationLive, page}]},
      {"builds", "Builds", [{EhosWeb.ApplicationLive, ~p"/applications/#{name}?tab=builds"}]},
      {"releases", "Releases", [{EhosWeb.PromotionsLive, ~p"/applications/#{name}/promotions"}]},
      {"environments", "Environments", [{EhosWeb.ApplicationLive, page}]},
      {"previews", "Previews",
       [{EhosWeb.ApplicationLive, ~p"/applications/#{name}?tab=template-defaults"}]},
      {"access", "Access",
       [{{"ehos.application.register", :within_application}, ~p"/applications/#{name}?tab=roles"}]},
      {"domains", "Domains", [{EhosWeb.DomainsLive, ~p"/domains"}]},
      {"secrets", "Secrets", [{EhosWeb.ApplicationLive, page}]},
      {"logs", "Logs", [{EhosWeb.LogsLive, ~p"/applications/#{name}/logs"}]},
      {"settings", "Settings",
       [{EhosWeb.DeploymentTrustsLive, ~p"/applications/#{name}/deployment-trusts"}]}
    ]
  end

  # Each check asked once, as several parts name the same page.
  defp visible(definitions, person, application) do
    permitted =
      for {_id, _label, parts} <- definitions,
          {check, _to} <- parts,
          uniq: true,
          into: %{},
          do: {check, permits?(person, check, application)}

    for {id, label, parts} <- definitions,
        {_check, to} <- [Enum.find(parts, fn {check, _to} -> Map.fetch!(permitted, check) end)],
        do: %{id: id, label: label, to: to}
  end

  defp permits?(nil, _check, _application), do: false
  defp permits?(_person, :signed_in, _application), do: true

  defp permits?(person, check, application),
    do: Authorize.permits?(person, authorize(check), application)

  defp authorize({_capability, _scope} = check), do: check
  defp authorize(:signed_in), do: :signed_in
  defp authorize(page) when is_atom(page), do: page.__authorize__()
end
