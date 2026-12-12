defmodule EhosWeb.Objects do
  @moduledoc """
  The console's three objects, the application, the installation and the account, and the tabs
  each shows to a person (D-223).

  A tab is made of parts: the pages of today that show its content, each with its check (`t:check/0`),
  asked as the page asks it. A tab shows when one of its parts lets the person in, and links to the first such
  part, so each part keeps the capability of the page it came from (D-82). The page that draws a
  tab shows each part only to a person whom that part lets in.
  """

  use EhosWeb, :verified_routes

  alias Ehos.Accounts.Person
  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Authority
  alias Ehos.Secrets
  alias Ehos.TemplateEntries
  alias EhosWeb.Authorize

  @typedoc """
  One tab: its id, its label, where it leads for this person, and the addresses of its parts,
  without a fragment or a query.
  """
  @type tab :: %{id: String.t(), label: String.t(), to: String.t(), paths: [String.t()]}

  @typedoc """
  What lets a person into a part:

    - a page, by its `EhosWeb.Authorize` check;
    - a capability with its scope, as `EhosWeb.Authorize` names one;
    - `:signed_in`, or `:console` for a page of the console (D-131);
    - `{:applies, fun}`, a question of a context about the person's scope and the application,
      the one the page asks before it shows the part;
    - `{:all, checks}`, for a part a page shows to fewer people than it lets in: the page and what
      the part asks.
  """
  @type check ::
          module()
          | Authorize.check()
          | :signed_in
          | :console
          | {:applies, (Scope.t(), Application.t() | nil -> boolean())}
          | {:all, [check()]}

  @doc """
  The tabs of the installation or of the account that `person`, who holds `held`
  (`Ehos.Authority.held/1`), may open, in their order.
  """
  @spec tabs(:installation | :account, Person.t() | nil, Authority.held()) :: [tab()]
  def tabs(object, person, held) when object in [:installation, :account],
    do: visible(definitions(object), {person, held}, nil)

  @doc "The tabs of `application` that `person`, who holds `held`, may open, in their order."
  @spec tabs(:application, Person.t() | nil, Authority.held(), Application.t()) :: [tab()]
  def tabs(:application, person, held, %Application{} = application),
    do: visible(definitions(:application, application), {person, held}, application)

  @doc """
  The title of `person`'s account: their name, or their email address while they have none. The
  frame shows the address under it, so the title does not repeat it.
  """
  @spec account_title(Person.t()) :: String.t()
  def account_title(%Person{name: name}) when is_binary(name) and name != "", do: name
  def account_title(%Person{email: email}), do: email

  @doc """
  The frame of `application` as `EhosWeb.ObjectHooks` assigns it, `%{kind, title, tabs}`, for a
  page that keeps its own refusal and draws the frame only when `person` holds one of the
  capabilities of its tabs within `application` and may open one of its tabs; or nil, so that such
  a page does not say that an application of that name exists.
  """
  @spec application_object(Person.t() | nil, Authority.held(), Application.t()) :: map() | nil
  def application_object(person, held, %Application{} = application) do
    check = {application_capabilities(), :within_application}

    with true <- Authorize.permits?(held, check, application),
         [_ | _] = tabs <- tabs(:application, person, held, application) do
      %{kind: :application, title: application.name, tabs: tabs}
    else
      _none -> nil
    end
  end

  @doc """
  The capabilities that the parts of an application's tabs name, at any scope: what
  `EhosWeb.ObjectHooks` asks before it reads which tabs a person may open.
  """
  @spec application_capabilities() :: [String.t()]
  def application_capabilities,
    do: capabilities(definitions(:application, %Application{name: "_"}))

  @doc "The capabilities of the parts of the installation's tabs: for the record of a refusal."
  @spec installation_capabilities() :: [String.t()]
  def installation_capabilities, do: capabilities(definitions(:installation))

  defp capabilities(definitions) do
    for {_id, _label, parts} <- definitions,
        {check, _to} <- parts,
        {capability, scope} <- atoms(check),
        scope in [:platform, :anywhere, :within_application],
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
      # The records of the installation, and the domains of every application for a domain
      # manager.
      {"domains", "Domains",
       [
         {EhosWeb.InstallationDomainLive, ~p"/installation/domain"},
         {EhosWeb.DomainsLive, ~p"/domains"}
       ]},
      {"assistant-clients", "AI assistant clients",
       [{EhosWeb.AssistantClientsLive, ~p"/assistant-clients"}]},
      # The page shows the requests to send mail only to whoever manages mail.
      {"mail", "Mail",
       [
         {{:all, [EhosWeb.InstallationLive, {"ehos.mail.manage", :platform}]},
          ~p"/installation" <> "#mail-requests"}
       ]},
      {"logs", "Logs", [{EhosWeb.PlatformLogsLive, ~p"/logs"}]},
      {"audit", "Audit", [{EhosWeb.AuditLive, ~p"/audit"}]}
    ]
  end

  # Profile and Sign-ins are the settings of anyone signed in, two tabs of one page; the theme of
  # Profile has a page of its own too, and so do the GitHub accounts of its row GitHub, which only
  # the console's people have (D-222). The other tabs are pages of the console (D-131).
  defp definitions(:account) do
    [
      {"roles", "Roles", [{:console, ~p"/me"}]},
      {"profile", "Profile",
       [
         {:signed_in, ~p"/people/settings"},
         {:signed_in, ~p"/system/settings"},
         {:console, ~p"/github-accounts"}
       ]},
      {"sign-ins", "Sign-ins", [{:signed_in, ~p"/people/settings?tab=sign-ins"}]},
      {"assistants", "AI assistants", [{:console, ~p"/me/assistants"}]},
      {"credentials", "Credentials", [{:console, ~p"/credentials"}]},
      {"data-sessions", "Data sessions", [{:console, ~p"/me/sessions"}]},
      {"activity", "Activity", [{:console, ~p"/me/activity"}]}
    ]
  end

  # The tabs of an application link to the pages of today, most of them a tab of
  # `EhosWeb.ApplicationLive`; the page shows each part to whom it lets in.
  defp definitions(:application, %Application{name: name}) do
    page = ~p"/applications/#{name}"

    [
      {"overview", "Overview", [{EhosWeb.ApplicationLive, page}]},
      # D-146: the builds, and the deployment of an image by hand for whoever may deploy.
      {"builds", "Builds",
       [
         {EhosWeb.ApplicationLive, ~p"/applications/#{name}?tab=builds"},
         {within(EhosWeb.DeployLive), ~p"/deploy?application=#{name}"}
       ]},
      {"releases", "Releases", [{EhosWeb.PromotionsLive, ~p"/applications/#{name}/promotions"}]},
      {"environments", "Environments",
       [{EhosWeb.ApplicationLive, ~p"/applications/#{name}?tab=environments"}]},
      {"previews", "Previews",
       [
         {{:all, [EhosWeb.ApplicationLive, {:applies, &previews?/2}]},
          ~p"/applications/#{name}?tab=template-defaults"}
       ]},
      # The roles and their versions, and the role bindings for whoever manages them.
      {"access", "Access",
       [
         {{"ehos.application.register", :within_application},
          ~p"/applications/#{name}?tab=roles"},
         {within(EhosWeb.BindingsLive), ~p"/bindings"}
       ]},
      {"domains", "Domains", [{EhosWeb.DomainsLive, ~p"/domains"}]},
      # D-103: the secrets of an environment, for whoever manages or deploys there.
      {"secrets", "Secrets",
       [
         {{:all,
           [
             EhosWeb.ApplicationLive,
             {["ehos.secret.manage", "ehos.application.deploy"], :within_application}
           ]}, ~p"/applications/#{name}?tab=secrets"}
       ]},
      {"logs", "Logs", [{EhosWeb.LogsLive, ~p"/applications/#{name}/logs"}]},
      {"settings", "Settings",
       [{EhosWeb.DeploymentTrustsLive, ~p"/applications/#{name}/deployment-trusts"}]}
    ]
  end

  # A page that opens to whoever holds its capability anywhere is a part of an application's tab
  # only for whoever holds it within that application.
  defp within(page) do
    {capability, :anywhere} = page.__authorize__()
    {:all, [page, {capability, :within_application}]}
  end

  # What `EhosWeb.ApplicationLive` asks before it shows the tab of the environment templates.
  defp previews?(scope, application) do
    Secrets.manageable?(scope, application, :application) or
      TemplateEntries.settable?(scope, application) or
      TemplateEntries.service_entries_readable?(scope, application)
  end

  # Each check asked once, as several parts name the same page or the same capability.
  defp visible(definitions, viewer, application) do
    checks =
      for {_id, _label, parts} <- definitions,
          {check, _to} <- parts,
          atom <- atoms(check),
          uniq: true,
          do: atom

    permitted = Map.new(checks, &{&1, permits?(viewer, &1, application)})

    for {id, label, parts} <- definitions,
        {_check, to} <- [Enum.find(parts, &all?(&1, permitted))],
        do: %{id: id, label: label, to: to, paths: Enum.map(parts, &path/1)}
  end

  defp all?({check, _to}, permitted), do: Enum.all?(atoms(check), &Map.fetch!(permitted, &1))

  defp path({_check, to}), do: to |> String.split(["#", "?"]) |> hd()

  # The checks a part's check is made of, each a page's as `EhosWeb.Authorize` names it.
  defp atoms({:all, checks}), do: Enum.flat_map(checks, &atoms/1)
  defp atoms({:applies, _fun} = check), do: [check]
  defp atoms(check) when check in [:signed_in, :console], do: [check]
  defp atoms({_capability, _scope} = check), do: [check]
  defp atoms(page) when is_atom(page), do: [page.__authorize__()]

  defp permits?({nil, _held}, _check, _application), do: false
  defp permits?(_viewer, :signed_in, _application), do: true
  defp permits?({_person, held}, :console, _application), do: Authorize.console?(held)

  defp permits?({person, _held}, {:applies, fun}, application),
    do: fun.(Scope.for_person(person), application)

  defp permits?({_person, held}, check, application),
    do: Authorize.permits?(held, check, application)
end
