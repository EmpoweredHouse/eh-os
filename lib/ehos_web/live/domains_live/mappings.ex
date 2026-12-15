defmodule EhosWeb.DomainsLive.Mappings do
  @moduledoc """
  The card of mapped domains and its form that maps one (D-155), which the installation's page of
  the domains of every application (`EhosWeb.DomainsLive`) and an application's tab Domains
  (`EhosWeb.ApplicationDomainsLive`) both show: `assign_mappings/2` reads them at mount, for one
  application or for all, `<.mappings_card>` draws them, and `draft/2` and `map/2` answer the
  form's events.
  """

  use EhosWeb, :html

  import Phoenix.LiveView, only: [put_flash: 3, push_navigate: 2, stream: 4]

  alias Ehos.Domains
  alias EhosWeb.DomainsLive
  alias EhosWeb.Forms
  alias Phoenix.LiveView.Socket

  @types %{domain: :string, target: :string, entry: :string}

  @doc """
  Assigns the mappings and what a domain may be mapped to, of the application that
  `application: name` names, or of every application without it; `{:error, :forbidden}` for a
  person without `ehos.domain.manage`.
  """
  @spec assign_mappings(Socket.t(), [{:application, String.t()}]) ::
          {:ok, Socket.t()} | {:error, :forbidden}
  def assign_mappings(socket, opts \\ []) do
    scope = socket.assigns.current_scope

    with {:ok, mappings} <- Domains.list(scope, opts),
         {:ok, choices} <- Domains.choices(scope, opts) do
      {blocked, allowed} = allowed()

      {:ok,
       socket
       |> assign(
         of_application: opts[:application],
         choices: choices,
         allowed: allowed,
         blocked: blocked,
         form: map_form(%{}),
         count: length(mappings)
       )
       |> stream(:domains, mappings, dom_id: &dom_id/1)}
    end
  end

  # The domains a person may map under, or why none can be mapped now.
  defp allowed do
    case Domains.allowed() do
      {:ok, allowed} -> {nil, allowed}
      {:error, reason} -> {reason, []}
    end
  end

  @doc "Keeps what a person types in the form."
  @spec draft(map(), Socket.t()) :: Socket.t()
  def draft(params, socket), do: assign(socket, :form, map_form(given(params)))

  @doc """
  Maps the domain the form names and opens its page, or says why EHOS refused it under its field,
  or in the flash when the form does not show that field. On an application's tab, a target of
  another application is refused as one EHOS does not know.
  """
  @spec map(map(), Socket.t()) :: Socket.t()
  def map(params, socket) do
    given = given(params)
    {application, environment} = target(given["target"])

    if mappable?(application, socket.assigns.of_application),
      do: map(socket, given, application, environment),
      else: refused(socket, given, :not_found)
  end

  # The installation's page maps to any application, an application's tab to its own alone.
  defp mappable?(_application, nil), do: true
  defp mappable?(application, of_application), do: application == of_application

  defp map(socket, given, application, environment) do
    asked = %{
      "domain" => given["domain"],
      "application" => application,
      "environment" => environment,
      "entry" => entry(socket.assigns.choices, given)
    }

    case Domains.map(socket.assigns.current_scope, asked) do
      {:ok, mapping} ->
        socket
        |> put_flash(:info, "You mapped #{mapping.name}. Make its DNS record now.")
        |> push_navigate(to: ~p"/domains/#{mapping.name}")

      {:error, reason} ->
        refused(socket, given, reason)
    end
  end

  attr :title, :string, required: true
  attr :application, :string, default: nil, doc: "the application of an application's tab"
  attr :domains, :any, required: true, doc: "the stream of mappings"
  attr :count, :integer, required: true
  attr :form, :any, required: true
  attr :choices, :list, required: true
  attr :allowed, :list, required: true
  attr :blocked, :atom, default: nil
  slot :description, required: true

  @doc "The card of mapped domains, with the form that maps one in its head."
  @spec mappings_card(map()) :: Phoenix.LiveView.Rendered.t()
  def mappings_card(assigns) do
    ~H"""
    <.table_card id="mappings" title={@title} count={@count}>
      <:description>{render_slot(@description)}</:description>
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
        <.notice id="mapping-blocked" kind={:error}>{DomainsLive.refusal(@blocked)}</.notice>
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
              placeholder={"#{@application || "ledger"}.#{List.first(@allowed)}"}
              autocomplete="off"
              required
            />
            <.input
              field={@form[:target]}
              type="select"
              label={if(@application, do: "Environment", else: "Application")}
              options={targets(@choices, @application)}
              prompt={
                if(@application,
                  do: "Choose a production environment",
                  else: "Choose an application and its environment"
                )
              }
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
          No mapped domains. A domain shows here when a person maps it to {@application ||
            "an application"}.
        </span>
      </:empty>
      <.table
        id="domains"
        rows={@domains}
        row_id={fn {id, _mapping} -> id end}
        row_link={fn {_id, mapping} -> {:navigate, ~p"/domains/#{mapping.name}"} end}
        row_label={fn {_id, mapping} -> mapping.name end}
      >
        <:col :let={{_id, mapping}} label="Domain">
          <span class="font-mono text-fg">{mapping.name}</span>
        </:col>
        <:col :let={{_id, mapping}} label={if(@application, do: "Environment", else: "Mapped to")}>
          {if(@application,
            do: mapping.environment,
            else: "#{mapping.application} in #{mapping.environment}"
          )}
          <span :if={mapping.entry != "web"} class="text-fg-tertiary">
            (entry {mapping.entry})
          </span>
        </:col>
        <:col :let={{_id, mapping}} label="State">
          <.badge kind={DomainsLive.state_kind(DomainsLive.shown(mapping))}>
            {DomainsLive.state_label(DomainsLive.shown(mapping))}
          </.badge>
        </:col>
        <:col :let={{_id, mapping}} label="Added by">{mapping.mapped_by || "Unknown"}</:col>
        <:col :let={{_id, mapping}} label="Added">
          {Calendar.strftime(mapping.mapped_at, "%Y-%m-%d %H:%M UTC")}
        </:col>
      </.table>
    </.table_card>
    """
  end

  # A refusal of a field the form does not show, as the entry of an application with one, is said
  # in the flash.
  defp refused(socket, given, reason) do
    case shown_field(field(reason), socket.assigns.choices, given) do
      nil ->
        socket |> assign(:form, map_form(given)) |> put_flash(:error, DomainsLive.refusal(reason))

      field ->
        assign(socket, :form, map_form(given, [{field, DomainsLive.refusal(reason)}]))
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

  # An application's tab names only the environment: the application is the tab's.
  defp targets(choices, nil),
    do:
      for(
        c <- choices,
        do: {"#{c.application} in #{c.environment}", "#{c.application}/#{c.environment}"}
      )

  defp targets(choices, _application),
    do: for(c <- choices, do: {c.environment, "#{c.application}/#{c.environment}"})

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
end
