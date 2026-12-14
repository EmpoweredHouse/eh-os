defmodule EhosWeb.AssistantClientsLive do
  @moduledoc """
  The installation's tab AI assistant clients (D-223), at `/installation/assistant-clients`. It
  shows the AI assistants' clients the installation lists (D-214): the AI assistants EHOS knows,
  each listed with one action while the chart names its host (D-219); each listed URL, whether it is
  a program on the person's computer, who listed it and when; a form that lists any other URL, and a
  button that removes one and ends its sign-ins.

  It needs `ehos.assistant_client.manage` at the platform. `GET`, `POST` and `DELETE
  /api/v1/assistant-clients` do the same, from the same functions (`Ehos.SignIn.AssistantClients`),
  which check and record each decision.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, "ehos.assistant_client.manage"

  import EhosWeb.InstallationComponents

  on_mount {EhosWeb.ObjectHooks, :installation}

  alias Ehos.SignIn.{AssistantClients, KnownAssistants}
  alias EhosWeb.Forms

  @types %{url: :string, on_computer: :boolean}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.installation_frame object={@object} active="assistant-clients" />

      <.table_card
        id="assistant-clients"
        title="AI assistant clients"
        count={length(@known) + @client_count}
      >
        <:description>
          People can sign in to EHOS from the AI assistants allowed here, such as claude.ai. An AI
          assistant sends what it reads in an application to its provider.
          <.docs_link path={guide()}>Allow an AI assistant</.docs_link>
        </:description>
        <:actions>
          <.button
            id="list-assistant-client"
            phx-click={JS.toggle_class("hidden", to: "#add-assistant-client")}
            aria-controls="add-assistant-client"
          >
            List another client
          </.button>
        </:actions>
        <:form>
          <section id="add-assistant-client" class="hidden space-y-2">
            <p id="add-assistant-client-explained" class="text-sm">
              For an AI assistant that is not in the list below, give the URL of its client. The
              URL is the address of the client's metadata document, which the AI assistant
              publishes. Its host must be one that the installation names: <span
                id="assistant-client-hosts"
                class="font-mono"
              >{hosts(@hosts)}</span>.
            </p>
            <.form
              for={@form}
              id="assistant-client-form"
              phx-change="draft"
              phx-submit="add"
              class="max-w-2xl space-y-2"
            >
              <.input
                field={@form[:url]}
                type="text"
                label="Client URL"
                placeholder="https://claude.ai/oauth/mcp-oauth-client-metadata"
                autocomplete="off"
                required
              />
              <.input
                field={@form[:on_computer]}
                type="checkbox"
                label="A program on the person's computer, such as Claude Code"
              />
              <p class="text-sm text-fg-tertiary">
                A program on the person's computer receives the sign-in on a local port. Any
                program on that computer can use the same URL, so EHOS tells the person at each
                sign-in.
              </p>
              <.button id="add-assistant-client-submit" variant="primary">List client</.button>
            </.form>
          </section>
        </:form>
        <:empty>
          <span id="no-assistants">
            No AI assistant clients. A client shows here when an administrator lists its URL.
          </span>
        </:empty>

        <section id="known-assistants">
          <.table id="known-assistant-list" rows={@known} row_id={&"known-assistant-#{&1.name}"}>
            <:col :let={assistant} label="AI assistant">
              {assistant.title}
              <span class="block text-xs text-fg-tertiary">Known to EHOS</span>
            </:col>
            <:col :let={assistant} label="Kind">{kind(assistant.on_computer)}</:col>
            <:col :let={assistant} label="State">
              <span id={"known-assistant-state-#{assistant.name}"}>{state(assistant)}</span>
            </:col>
            <:action :let={assistant}>
              <.button
                :if={not assistant.listed and not assistant.listed_as_other_kind}
                id={"allow-known-assistant-#{assistant.name}"}
                variant="primary"
                phx-click="allow"
                phx-value-name={assistant.name}
                disabled={not assistant.host_named}
              >
                Allow {assistant.title}
              </.button>
            </:action>
          </.table>
        </section>

        <p id="assistant-clients-removal" class="border-t border-line-faint px-4 py-3 text-sm">
          The clients listed by URL. If you remove a client, EHOS ends each sign-in from it within
          10 minutes.
        </p>
        <.table
          id="assistant-client-list"
          rows={@streams.clients}
          row_id={fn {id, _client} -> id end}
          align="middle"
        >
          <:col :let={{_id, client}} label="Client URL">
            <span class="font-mono">{client.url}</span>
            <span class="block text-xs text-fg-tertiary">Listed by URL</span>
          </:col>
          <:col :let={{_id, client}} label="Kind">
            {kind(client.on_computer)}
          </:col>
          <:col :let={{_id, client}} label="Listed by">{client.listed_by || "Unknown"}</:col>
          <:col :let={{_id, client}} label="Listed, UTC">
            {Calendar.strftime(client.listed_at, "%Y-%m-%d %H:%M")}
          </:col>
          <:action :let={{_id, client}}>
            <.button
              id={"remove-assistant-client-#{client.id}"}
              phx-click="remove"
              phx-value-id={client.id}
              data-confirm={"Remove #{client.url}? People can no longer sign in from it, and EHOS ends each sign-in from it. You can list it again later."}
            >
              Remove client
            </.button>
          </:action>
          <:empty>
            <span id="no-assistant-clients">
              No clients listed by URL. A client shows here when an administrator lists its URL.
            </span>
          </:empty>
        </.table>
      </.table_card>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    case AssistantClients.list(socket.assigns.current_scope) do
      {:ok, clients} ->
        {:ok,
         socket
         |> assign(
           form: client_form(%{}),
           hosts: AssistantClients.hosts(),
           known: AssistantClients.known(clients),
           client_count: length(clients)
         )
         |> stream(:clients, clients, dom_id: &dom_id/1)}

      {:error, :forbidden} ->
        {:ok, socket |> put_flash(:error, refusal(:forbidden)) |> redirect(to: ~p"/")}
    end
  end

  @impl true
  def handle_event("draft", params, socket),
    do: {:noreply, assign(socket, :form, client_form(given(params)))}

  def handle_event("allow", %{"name" => name}, socket) when is_binary(name) do
    case AssistantClients.add(socket.assigns.current_scope, %{"known" => name}) do
      {:ok, client} ->
        {:noreply,
         socket
         |> stream_insert(:clients, client, dom_id: &dom_id/1)
         |> update(:client_count, &(&1 + 1))
         |> refresh_known()
         |> put_flash(:info, "You allowed #{title(client.url)}. People can now sign in from it.")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, refusal(reason))}
    end
  end

  def handle_event("add", params, socket) do
    given = given(params)

    case AssistantClients.add(socket.assigns.current_scope, given) do
      {:ok, client} ->
        {:noreply,
         socket
         |> assign(:form, client_form(%{}))
         |> stream_insert(:clients, client, dom_id: &dom_id/1)
         |> update(:client_count, &(&1 + 1))
         |> refresh_known()
         |> put_flash(:info, "You listed #{client.url}. People can now sign in from it.")}

      {:error, reason}
      when reason in [
             :invalid_url,
             :port,
             :host_not_named,
             :taken,
             :listed_as_web_client,
             :listed_on_computer
           ] ->
        {:noreply, assign(socket, :form, client_form(given, url: refusal(reason)))}

      {:error, reason} ->
        {:noreply,
         socket |> assign(:form, client_form(given)) |> put_flash(:error, refusal(reason))}
    end
  end

  def handle_event("remove", %{"id" => id}, socket) do
    case AssistantClients.remove(socket.assigns.current_scope, id) do
      {:ok, client} ->
        {:noreply,
         socket
         |> stream_delete_by_dom_id(:clients, dom_id(client))
         |> update(:client_count, &(&1 - 1))
         |> refresh_known()
         |> put_flash(:info, "You removed #{client.url}. EHOS ends each sign-in from it.")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, refusal(reason))}
    end
  end

  # Only the form's own fields, as strings: a crafted event can send anything.
  defp given(%{"assistant_client" => %{} = client}),
    do:
      for(
        {key, value} <- client,
        key in ["url", "on_computer"],
        is_binary(value),
        into: %{},
        do: {key, value}
      )

  defp given(_params), do: %{}

  defp client_form(params, errors \\ []),
    do: Forms.form(@types, params, as: :assistant_client, errors: errors)

  defp dom_id(client), do: "assistant-client-#{client.id}"

  # The known assistants' state after a listing or a removal; a reading refused now, because the
  # person lost the capability, leaves the page as it was.
  defp refresh_known(socket) do
    case AssistantClients.list(socket.assigns.current_scope) do
      {:ok, clients} -> assign(socket, :known, AssistantClients.known(clients))
      {:error, :forbidden} -> socket
    end
  end

  defp kind(true), do: "Program on the computer"
  defp kind(false), do: "Web"

  defp other_kind(true), do: "web client"
  defp other_kind(false), do: "program on the computer"

  defp state(%{listed: true}), do: "Allowed"

  defp state(%{host_named: false, host: host}),
    do:
      "The installation does not name #{host}. Add #{host} to the chart value " <>
        "governance.assistants.clientHosts, then upgrade the installation."

  defp state(%{listed_as_other_kind: true, on_computer: on_computer, title: title}),
    do:
      "Its URL is listed as a #{other_kind(on_computer)}. To allow #{title}, remove that client " <>
        "from the list below. EHOS then ends each sign-in from it."

  defp state(_assistant), do: "Not allowed"

  defp title(url) do
    case KnownAssistants.by_url(url) do
      nil -> url
      assistant -> assistant.title
    end
  end

  defp hosts([]), do: "none"
  defp hosts(hosts), do: Enum.join(hosts, ", ")

  @doc "The anchor of the installation guide that says how to allow an AI assistant."
  @spec guide() :: String.t()
  def guide, do: "INSTALLING.md#allow-an-ai-assistant"

  @doc """
  What the console says of a refused listing, removal or reading, which EHOS's API says too
  (`EhosWeb.AssistantClientController`).
  """
  @spec refusal(term()) :: String.t()
  def refusal(:forbidden),
    do:
      "Listing an AI assistant client needs ehos.assistant_client.manage. Ask an administrator " <>
        "of EHOS for the role ehos.administrator."

  def refusal(:invalid_url),
    do:
      "This is not the URL of a client's metadata document. Use an https URL with a path, such " <>
        "as https://claude.ai/oauth/mcp-oauth-client-metadata."

  def refusal(:port),
    do: "EHOS reaches a client's host on port 443 only. Remove the port from the URL."

  def refusal(:host_not_named),
    do:
      "The installation does not name this host for AI assistant clients. Add the host to the " <>
        "chart value governance.assistants.clientHosts, then list the URL."

  def refusal(:taken), do: "This URL is listed already."

  def refusal(:listed_as_web_client),
    do:
      "This URL is listed already as a web client. To list it as a program on the computer, " <>
        "remove the listed client first. EHOS then ends each sign-in from it."

  def refusal(:listed_on_computer),
    do:
      "This URL is listed already as a program on the computer. To list it as a web client, " <>
        "remove the listed client first. EHOS then ends each sign-in from it."

  def refusal(:unknown_assistant),
    do:
      "EHOS does not know an AI assistant of this name. Use one of " <>
        Enum.map_join(KnownAssistants.all(), ", ", & &1.name) <>
        ", or list the URL of its client."

  def refusal(:not_found),
    do: "EHOS has no listed client of this id. Run ehosctl assistant-clients to see the clients."
end
