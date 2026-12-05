defmodule EhosWeb.AssistantClientsLive do
  @moduledoc """
  The AI assistants' clients the installation lists (D-214), at `/assistant-clients`: each URL,
  whether it is a program on the person's computer, who listed it and when, a form that lists a
  URL, and a button that removes one and ends its sign-ins.

  It needs `ehos.assistant_client.manage` at the platform. `GET`, `POST` and `DELETE
  /api/v1/assistant-clients` do the same, from the same functions (`Ehos.SignIn.AssistantClients`),
  which check and record each decision.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, "ehos.assistant_client.manage"

  alias Ehos.SignIn.AssistantClients
  alias EhosWeb.Forms

  @types %{url: :string, on_computer: :boolean}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        AI assistant clients
        <:subtitle>
          People can sign in to EHOS from the AI assistants listed here, such as claude.ai. An AI
          assistant sends what it reads in an application to its provider.
          <.docs_link path={guide()}>Allow an AI assistant</.docs_link>
        </:subtitle>
      </.header>

      <.section id="add-assistant-client" title="List an AI assistant client">
        <:description>
          The URL is the address of the client's metadata document, which the AI assistant
          publishes. Its host must be one that the installation names: <span
            id="assistant-client-hosts"
            class="font-mono"
          >{hosts(@hosts)}</span>.
        </:description>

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
            A program on the person's computer receives the sign-in on a local port. Any program
            on that computer can use the same URL, so EHOS tells the person at each sign-in.
          </p>
          <.button id="add-assistant-client-submit" variant="primary">List client</.button>
        </.form>
      </.section>

      <.section id="assistant-clients" title="Listed AI assistant clients">
        <:description>
          If you remove a client, EHOS ends each sign-in from it within 10 minutes.
        </:description>
        <.table
          id="assistant-client-list"
          rows={@streams.clients}
          row_id={fn {id, _client} -> id end}
          align="middle"
        >
          <:col :let={{_id, client}} label="Client URL">
            <span class="font-mono">{client.url}</span>
          </:col>
          <:col :let={{_id, client}} label="Kind">
            {if(client.on_computer, do: "Program on the computer", else: "Web")}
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
              No AI assistant clients. A client shows here when an administrator lists its URL.
            </span>
          </:empty>
        </.table>
      </.section>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    case AssistantClients.list(socket.assigns.current_scope) do
      {:ok, clients} ->
        {:ok,
         socket
         |> assign(form: client_form(%{}), hosts: AssistantClients.hosts())
         |> stream(:clients, clients, dom_id: &dom_id/1)}

      {:error, :forbidden} ->
        {:ok, socket |> put_flash(:error, refusal(:forbidden)) |> redirect(to: ~p"/")}
    end
  end

  @impl true
  def handle_event("draft", params, socket),
    do: {:noreply, assign(socket, :form, client_form(given(params)))}

  def handle_event("add", params, socket) do
    given = given(params)

    case AssistantClients.add(socket.assigns.current_scope, given) do
      {:ok, client} ->
        {:noreply,
         socket
         |> assign(:form, client_form(%{}))
         |> stream_insert(:clients, client, dom_id: &dom_id/1)
         |> put_flash(:info, "You listed #{client.url}. People can now sign in from it.")}

      {:error, reason} when reason in [:invalid_url, :port, :host_not_named, :taken] ->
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

  def refusal(:not_found),
    do: "EHOS has no listed client of this id. Run ehosctl assistant-clients to see the clients."
end
