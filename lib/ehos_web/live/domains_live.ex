defmodule EhosWeb.DomainsLive do
  @moduledoc """
  A page under the installation's tab Domains (D-223), at `/installation/domains/applications`: the
  domains of the company's own mapped to applications (D-155): each mapping with what it is mapped
  to, its state, who added it and when, and a form that maps a domain to the public entry of an
  application in a production environment. Each mapping links to its page (`EhosWeb.DomainLive`),
  which shows the DNS record to make.

  It needs `ehos.domain.manage` at the platform. `GET` and `POST /api/v1/domains` do the same, from
  the same functions (`Ehos.Domains`), which check and record each decision.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, "ehos.domain.manage"

  import EhosWeb.InstallationComponents

  on_mount {EhosWeb.ObjectHooks, :installation}

  alias Ehos.Domains
  alias EhosWeb.Forms

  @types %{domain: :string, target: :string, entry: :string}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.installation_frame
        object={@object}
        active="domains"
        title="Domains of applications"
        path={[{"Domains", tab_to(@object, "domains")}]}
      />

      <.table_card id="mappings" title="Domains of applications" count={@count}>
        <:description>
          A domain of your company can show a production application in place of its own address.
          Your company makes one DNS record for each domain. Then EHOS gets a certificate for the
          domain from Let's Encrypt. Open a domain to see its DNS record and its state.
          <.docs_link path={guide()}>Map a domain to an application</.docs_link>
        </:description>
        <:actions :if={is_nil(@blocked)}>
          <.button
            id="map-domain-open"
            phx-click={JS.toggle_class("hidden", to: "#map-domain")}
            aria-controls="map-domain"
          >
            Map a domain
          </.button>
        </:actions>
        <:notice :if={@blocked}>
          <.notice id="mapping-blocked" kind={:error}>{refusal(@blocked)}</.notice>
        </:notice>
        <:form :if={is_nil(@blocked)}>
          <section id="map-domain" class={[@form.errors == [] && "hidden", "space-y-2"]}>
            <p id="map-domain-explained" class="text-sm">
              The domain must be under a domain that the installation allows: <span
                id="allowed-domains"
                class="font-mono"
              >{Enum.join(@allowed, ", ")}</span>.
              The application must have a deployment in a production environment.
            </p>

            <.form
              for={@form}
              id="map-form"
              phx-change="draft"
              phx-submit="map"
              class="max-w-2xl space-y-2"
            >
              <.input
                field={@form[:domain]}
                type="text"
                label="Domain"
                placeholder={"ledger.#{List.first(@allowed)}"}
                autocomplete="off"
                required
              />
              <.input
                field={@form[:target]}
                type="select"
                label="Application"
                options={targets(@choices)}
                prompt="Choose an application and its environment"
                required
              />
              <.input
                :if={entry_select?(@choices, @form[:target].value)}
                field={@form[:entry]}
                type="select"
                label="Entry"
                options={entries(@choices, @form[:target].value)}
              />
              <.notice :if={named_by(@choices, @form) != []} id="named-by">
                The deployments of {Enum.join(named_by(@choices, @form), ", ")} in this environment
                get credentials for this application at its own address. When the domain shows the
                application, that address stops answering, and their calls to it fail.
              </.notice>
              <.button id="map-submit" variant="primary">Map domain</.button>
            </.form>
          </section>
        </:form>
        <:empty>
          <span id="no-domains">
            No mapped domains. A domain shows here when a person maps it to an application.
          </span>
        </:empty>
        <.table
          id="domains"
          rows={@streams.domains}
          row_id={fn {id, _mapping} -> id end}
          row_link={fn {_id, mapping} -> {:navigate, ~p"/domains/#{mapping.name}"} end}
          row_label={fn {_id, mapping} -> mapping.name end}
        >
          <:col :let={{_id, mapping}} label="Domain">
            <span class="font-mono text-fg">{mapping.name}</span>
          </:col>
          <:col :let={{_id, mapping}} label="Mapped to">
            {mapping.application} in {mapping.environment}
            <span :if={mapping.entry != "web"} class="text-fg-tertiary">
              (entry {mapping.entry})
            </span>
          </:col>
          <:col :let={{_id, mapping}} label="State">
            <.badge kind={state_kind(shown(mapping))}>{state_label(shown(mapping))}</.badge>
          </:col>
          <:col :let={{_id, mapping}} label="Added by">{mapping.mapped_by || "Unknown"}</:col>
          <:col :let={{_id, mapping}} label="Added">
            {Calendar.strftime(mapping.mapped_at, "%Y-%m-%d %H:%M UTC")}
          </:col>
        </.table>
      </.table_card>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    with {:ok, mappings} <- Domains.list(scope),
         {:ok, choices} <- Domains.choices(scope) do
      {blocked, allowed} = allowed()

      {:ok,
       socket
       |> assign(
         choices: choices,
         allowed: allowed,
         blocked: blocked,
         form: map_form(%{}),
         count: length(mappings)
       )
       |> stream(:domains, mappings, dom_id: &dom_id/1)}
    else
      {:error, :forbidden} ->
        {:ok, socket |> put_flash(:error, refusal(:forbidden)) |> redirect(to: ~p"/")}
    end
  end

  # The domains a person may map under, or why none can be mapped now.
  defp allowed do
    case Domains.allowed() do
      {:ok, allowed} -> {nil, allowed}
      {:error, reason} -> {reason, []}
    end
  end

  @impl true
  def handle_event("draft", params, socket),
    do: {:noreply, assign(socket, :form, map_form(given(params)))}

  def handle_event("map", params, socket) do
    given = given(params)
    {application, environment} = target(given["target"])

    asked = %{
      "domain" => given["domain"],
      "application" => application,
      "environment" => environment,
      "entry" => entry(socket.assigns.choices, given)
    }

    case Domains.map(socket.assigns.current_scope, asked) do
      {:ok, mapping} ->
        {:noreply,
         socket
         |> put_flash(:info, "You mapped #{mapping.name}. Make its DNS record now.")
         |> push_navigate(to: ~p"/domains/#{mapping.name}")}

      {:error, reason} ->
        {:noreply, refused(socket, given, reason)}
    end
  end

  # A refusal of a field the form does not show, as the entry of an application with one, is said
  # in the flash.
  defp refused(socket, given, reason) do
    case shown_field(field(reason), socket.assigns.choices, given) do
      nil -> socket |> assign(:form, map_form(given)) |> put_flash(:error, refusal(reason))
      field -> assign(socket, :form, map_form(given, [{field, refusal(reason)}]))
    end
  end

  defp shown_field(:entry, choices, given),
    do: if(entry_select?(choices, given["target"]), do: :entry)

  defp shown_field(field, _choices, _given), do: field

  defp field(reason)
       when reason in [:invalid, :not_allowed, :public_suffix, :console_host, :apex, :taken],
       do: :domain

  defp field(reason)
       when reason in [:unknown_application, :unknown_environment, :not_found, :not_production],
       do: :target

  defp field(reason) when reason in [:not_public_entry, :entry_taken], do: :entry
  defp field(_reason), do: nil

  # Only the form's own fields, as strings: a crafted event can send anything.
  defp given(%{"mapping" => %{} = mapping}),
    do:
      for(
        {key, value} <- mapping,
        key in ["domain", "target", "entry"],
        is_binary(value),
        into: %{},
        do: {key, value}
      )

  defp given(_params), do: %{}

  defp map_form(params, errors \\ []),
    do: Forms.form(@types, params, as: :mapping, errors: errors)

  # A target is "<application>/<environment>", as the select offers it.
  defp target(value) when is_binary(value) do
    case String.split(value, "/") do
      [application, environment] -> {application, environment}
      _other -> {nil, nil}
    end
  end

  defp target(_value), do: {nil, nil}

  defp targets(choices),
    do:
      for(
        c <- choices,
        do: {"#{c.application} in #{c.environment}", "#{c.application}/#{c.environment}"}
      )

  defp choice(choices, value) do
    {application, environment} = target(value)
    Enum.find(choices, &(&1.application == application and &1.environment == environment))
  end

  # Whether the form shows the entry: only an application with more than one public entry.
  defp entry_select?(choices, target), do: length(entries(choices, target)) > 1

  defp entries(choices, value) do
    case choice(choices, value) do
      nil -> []
      choice -> choice.entries
    end
  end

  # The entry chosen; before a choice, the first, which the select shows; `web` with none.
  defp entry(choices, given) do
    case {given["entry"], entries(choices, given["target"])} do
      {entry, _entries} when is_binary(entry) and entry != "" -> entry
      {_none, [first | _rest]} -> first
      {_none, []} -> "web"
    end
  end

  defp named_by(choices, form) do
    given = %{"target" => form[:target].value, "entry" => form[:entry].value}

    case choice(choices, given["target"]) do
      %{named_by: named_by} -> if entry(choices, given) == "web", do: named_by, else: []
      nil -> []
    end
  end

  # A normal name is unique and holds only characters an HTML id may hold, so it is the id as it is:
  # replacing its dots would give `a-b.client.example` and `a.b.client.example` one row.
  defp dom_id(mapping), do: "domain-#{mapping.name}"

  @doc "The anchor of the installation guide that says how to map a domain to an application."
  @spec guide() :: String.t()
  def guide, do: "INSTALLING.md#map-a-domain-to-an-application"

  @doc "The state a mapping shows: `:removing` while it is removed, its own state otherwise."
  @spec shown(%{state: Ehos.Domains.Mapping.state(), removing: boolean()}) ::
          Ehos.Domains.Mapping.state() | :removing
  def shown(%{removing: true}), do: :removing
  def shown(%{state: state}), do: state

  @doc "The label of a mapping's state, as the console shows it."
  @spec state_label(Ehos.Domains.Mapping.state() | :removing) :: String.t()
  def state_label(:waiting_for_dns), do: "Waiting for DNS"
  def state_label(:issuing), do: "Issuing"
  def state_label(:switching), do: "Switching"
  def state_label(:active), do: "Active"
  def state_label(:failed), do: "Failed"
  def state_label(:lost), do: "Lost"
  def state_label(:removing), do: "Removing"

  @doc "The kind of badge a mapping's state shows as."
  @spec state_kind(Ehos.Domains.Mapping.state() | :removing) :: atom()
  def state_kind(:active), do: :accent
  def state_kind(state) when state in [:failed, :lost], do: :error
  def state_kind(_state), do: :neutral

  @doc """
  What the console says of a refused mapping, removal or reading, which EHOS's API says too
  (`EhosWeb.DomainController`).
  """
  @spec refusal(term()) :: String.t()
  def refusal(:forbidden),
    do:
      "Mapping a domain needs ehos.domain.manage. Ask an administrator of EHOS for the role " <>
        "ehos.administrator."

  def refusal(:not_public),
    do:
      "This installation has no public certificates, so it cannot map a domain. Install EHOS " <>
        "with public certificates first."

  def refusal(:values_unknown),
    do:
      "EHOS does not know the address of the server, so it cannot check a DNS record. Run " <>
        "ehosctl install again, with ehosctl 0.37 or later."

  def refusal(:none_allowed),
    do:
      "The installation allows no domains. Set the domains of your company that EHOS may map in " <>
        "the chart value environments.domains.allowed."

  def refusal(:invalid),
    do:
      "This is not a domain name. Type a name of at least two labels, such as ledger.client.example."

  def refusal(:not_allowed),
    do: "The installation does not allow this domain. Use a name under an allowed domain."

  def refusal(:public_suffix),
    do:
      "This domain is a public suffix, or is under one that the installation allows. Anyone can " <>
        "register a name under a public suffix, so EHOS does not map it."

  def refusal(:console_host),
    do: "This domain is the host of the console or under it. Use another domain."

  def refusal(:apex),
    do:
      "This domain is the apex of a DNS zone, which cannot hold a CNAME record. Use a name under " <>
        "it, such as ledger.client.example."

  def refusal(:unknown_application),
    do: "EHOS has no application of this name. Choose one that EHOS lists."

  def refusal(:unknown_environment),
    do: "EHOS has no environment of this name. Choose one that EHOS lists."

  def refusal(:not_found),
    do: "EHOS does not know this application, environment or domain. Choose one that EHOS lists."

  def refusal(:not_production),
    do: "This environment is ephemeral. Map a domain only in a production environment."

  def refusal(:not_public_entry),
    do:
      "The deployment of this application in this environment has no such public entry. Deploy " <>
        "it first, or choose another entry."

  def refusal(:taken), do: "This domain is mapped already. Remove its mapping first."

  def refusal(:entry_taken),
    do: "This entry has a mapped domain already. Remove that mapping first."

  # The crumb leads to the page of the tab Domains that this person may open.
  defp tab_to(object, id), do: Enum.find_value(object.tabs, &(&1.id == id && &1.to))
end
