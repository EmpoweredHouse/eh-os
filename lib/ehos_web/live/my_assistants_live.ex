defmodule EhosWeb.MyAssistantsLive do
  @moduledoc """
  Shows the signed-in person how to connect an AI assistant to EHOS (D-214, D-215): the MCP
  server's address of each environment they reach, each with a button that copies it, the steps
  to add an address in each AI assistant the installation lists, what they may allow when they
  sign in, and their sign-ins from AI assistants, each of which they may end. It needs no
  capability: it shows only what is the viewer's (D-82), as
  `Ehos.SignIn.AssistantConnections.for_person/1` reads it.
  """

  use EhosWeb, :live_view

  import EhosWeb.CopyComponents, only: [copy_button: 1]

  alias Ehos.SignIn.{AssistantClients, AssistantConnections, AssistantSignIns, Client}

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        AI assistants
        <:subtitle>
          This page shows how to use your applications from an AI assistant, such as claude.ai. The AI assistant signs in to EHOS as you, and it can do no more than you can do yourself.
          <.docs_link path="architecture/authority/assistants.md">AI assistants</.docs_link>
        </:subtitle>
      </.header>

      <.section id="mcp-addresses" title="Addresses">
        <:description>
          <%= if @connections.mcp_server do %>
            Add one of these addresses to your AI assistant. Each address connects the AI assistant to one environment.
          <% else %>
            <span id="no-mcp-server">
              This installation does not run the MCP server, so an AI assistant cannot connect to EHOS. The installation administrator can turn it on.
            </span>
          <% end %>
        </:description>
        <.table
          :if={@connections.mcp_server}
          id="mcp-addresses-list"
          rows={@connections.addresses}
          row_id={&address_id(&1, @connections.addresses)}
        >
          <:col :let={address} label="Environment">{address.environment}</:col>
          <:col :let={address} label="Address">
            <div class="flex items-start gap-2">
              <span
                id={address_id(address, @connections.addresses) <> "_text"}
                class="break-all font-mono text-fg"
              >
                {address.address}
              </span>
              <.copy_button
                id={address_id(address, @connections.addresses) <> "_copy"}
                value={address.address}
                label={"the address of #{address.environment}"}
              />
            </div>
          </:col>
        </.table>
      </.section>

      <div :if={@connections.mcp_server} class="divider" />

      <.section :if={@connections.mcp_server} id="assistant-steps" title="Add an address">
        <:description>
          <%= if @connections.assistants == [] do %>
            <span id="no-listed-assistants">
              No AI assistant can sign in yet. An administrator of the installation allows each AI assistant.
              <.link
                :if={@manages_clients?}
                id="assistant-clients-link"
                navigate={~p"/assistant-clients"}
                class="underline"
              >
                Allow an AI assistant
              </.link>
            </span>
          <% else %>
            Do these steps in the AI assistant. Use the address of the environment you want.
          <% end %>
        </:description>
        <div
          :for={assistant <- @connections.assistants}
          id={"assistant-#{assistant_id(assistant)}"}
          class="space-y-2"
        >
          <h3 class="text-sm font-medium text-fg">{assistant.title}</h3>
          <.assistant_steps assistant={assistant} production={production(@connections)} />
        </div>
      </.section>

      <div class="divider" />

      <.section id="assistant-consent" title="What the AI assistant may do">
        <:description>
          When the AI assistant signs in, EHOS asks you what it may do in that environment.
        </:description>
        <ul class="list-disc space-y-1 pl-5 text-sm">
          <li>
            <strong>Allow read access</strong>: the AI assistant can find and read what your applications show to AI assistants, and run their queries.
          </li>
          <li>
            <strong>Allow read and change access</strong>: the AI assistant can also send commands, as you can send them yourself.
          </li>
        </ul>
        <p class="text-sm">
          Your roles still apply. EHOS asks again at each sign-in, and you can end a sign-in below.
        </p>
      </.section>

      <div class="divider" />

      <%!-- D-214: each sign-in to EHOS from an AI assistant, until it ends; ended here. --%>
      <.section id="assistant-sign-ins" title="Signed-in AI assistants">
        <:description>
          An AI assistant stays signed in for up to 7 days, or up to 1 day without use.
          Each sign-in reaches one environment.
          If you change your password, EHOS also ends your sign-ins from AI assistants.
        </:description>
        <.table id="assistant-sign-in-list" rows={@streams.assistant_sign_ins} align="middle">
          <:col :let={{_id, sign_in}} label="AI assistant">
            <span id={"assistant-name-#{sign_in.id}"} class="block text-fg">
              {assistant(sign_in.client_id)}
            </span>
            <span class="block font-mono text-xs text-fg-tertiary">{sign_in.client_id}</span>
          </:col>
          <:col :let={{_id, sign_in}} label="Environment">
            <%= if sign_in.environment do %>
              {sign_in.environment}
            <% else %>
              <.badge kind={:error}>removed</.badge>
            <% end %>
          </:col>
          <:col :let={{_id, sign_in}} label="May">
            <span class="whitespace-nowrap">{may(sign_in.scopes)}</span>
          </:col>
          <:col :let={{_id, sign_in}} label="Signed in, UTC">{at(sign_in.signed_in_at)}</:col>
          <:col :let={{_id, sign_in}} label="Last used, UTC">{at(sign_in.last_used_at)}</:col>
          <:col :let={{_id, sign_in}} label="Ends by, UTC">{at(sign_in.ends_at)}</:col>
          <:action :let={{_id, sign_in}}>
            <.button
              id={"end-assistant-sign-in-#{sign_in.id}"}
              phx-click="end_assistant_sign_in"
              phx-value-id={sign_in.id}
              data-confirm="End this sign-in? The AI assistant stops within 10 minutes. You can sign in again from the AI assistant."
            >
              End sign-in
            </.button>
          </:action>
          <:empty>
            <span id="no-assistant-sign-ins">
              No AI assistants. An AI assistant shows here when you sign in to EHOS from it.
            </span>
          </:empty>
        </.table>
      </.section>
    </Layouts.app>
    """
  end

  attr :assistant, :map, required: true
  attr :production, :string, required: true

  # The steps of each known assistant, in the words of its own pages on 7 December 2026, kept
  # short; any other in general words.
  defp assistant_steps(%{assistant: %{name: "claude"}} = assigns) do
    ~H"""
    <ol class="list-decimal space-y-1 pl-5 text-sm">
      <li>In claude.ai, open <strong>Customize</strong> &gt; <strong>Connectors</strong>.</li>
      <li>Select <strong>+ Add</strong>, then <strong>Add custom connector</strong>.</li>
      <li>Paste the address, then select <strong>Continue</strong>.</li>
      <li>
        As the sign-in method, select <strong>OAuth</strong>
        with <strong>Claude's OAuth client (CIMD)</strong>, then select <strong>Add</strong>.
      </li>
      <li>Select <strong>Connect</strong>, then sign in to EHOS.</li>
    </ol>
    <p class="text-xs text-fg-tertiary">
      In a Team or Enterprise organization, an owner adds the connector, and you select <strong>Connect</strong>.
    </p>
    """
  end

  defp assistant_steps(%{assistant: %{name: "chatgpt"}} = assigns) do
    ~H"""
    <ol class="list-decimal space-y-1 pl-5 text-sm">
      <li>In ChatGPT on the web, open <strong>Plugins</strong>.</li>
      <li>Select <strong>+</strong>, then <strong>Add custom MCP server</strong>.</li>
      <li>Enter the name EHOS, and paste the address as the server URL.</li>
      <li>As the authentication, select <strong>OAuth</strong>.</li>
      <li>Accept the warning, then select <strong>Create as a plugin</strong>.</li>
      <li>Install the plugin, then sign in to EHOS.</li>
    </ol>
    <p class="text-xs text-fg-tertiary">
      ChatGPT Business, Enterprise and Edu workspaces can add an MCP server. In a workspace, an admin or an owner creates the plugin.
    </p>
    """
  end

  defp assistant_steps(%{assistant: %{name: "claude-code"}} = assigns) do
    assigns =
      assign(assigns, :command, "claude mcp add --transport http ehos #{assigns.production}")

    ~H"""
    <ol class="list-decimal space-y-1 pl-5 text-sm">
      <li>
        In a terminal, run this command. For another environment, use its address.
        <div class="mt-1 flex items-start gap-2">
          <code id="claude-code-command" class="break-all font-mono text-fg">{@command}</code>
          <.copy_button id="claude-code-command-copy" value={@command} label="the command" />
        </div>
      </li>
      <li>Start Claude Code, then run <code>/mcp</code>.</li>
      <li>Select <strong>ehos</strong>, then sign in to EHOS in the browser.</li>
    </ol>
    """
  end

  defp assistant_steps(assigns) do
    ~H"""
    <ol class="list-decimal space-y-1 pl-5 text-sm">
      <li>In the AI assistant, add a remote MCP server, also named a custom connector.</li>
      <li>Paste the address, and select OAuth as the sign-in.</li>
      <li>Connect, then sign in to EHOS.</li>
    </ol>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    {:ok,
     socket
     |> assign(:connections, AssistantConnections.for_person(scope))
     |> assign(:manages_clients?, AssistantClients.manages?(scope))
     |> stream_assistant_sign_ins()}
  end

  defp stream_assistant_sign_ins(socket) do
    scope = socket.assigns.current_scope

    stream(socket, :assistant_sign_ins, AssistantSignIns.list(scope, scope.person.id),
      reset: true
    )
  end

  defp production(%{addresses: [%{address: address} | _others]}), do: address

  # A row's id. An environment's name holds no `_`, so the root's id and the suffixes `_text` and
  # `_copy` meet no environment's, an ephemeral one named `production` or `root` included.
  defp address_id(%{address: address}, [%{address: address} | _others]), do: "mcp-address_root"
  defp address_id(%{environment: environment}, _addresses), do: "mcp-address-" <> environment

  # A known assistant by its name, any other by its URL, encoded to fit an id.
  defp assistant_id(%{name: nil, url: url}),
    do: "other-" <> Base.url_encode64(url, padding: false)

  defp assistant_id(%{name: name}), do: name

  # The name a person knows the assistant by: the MCP Inspector, or the host of the address that
  # names a listed client, whose whole address shows under it.
  defp assistant(client_id) do
    cond do
      client_id == Client.inspector_id() -> "MCP Inspector"
      URI.parse(client_id).host in [nil, ""] -> client_id
      true -> URI.parse(client_id).host
    end
  end

  defp may(scopes) do
    if "ehos.mcp.write" in scopes, do: "read and change", else: "read"
  end

  # In UTC, as the column's head says, on one line.
  defp at(%DateTime{} = at) do
    assigns = %{at: Calendar.strftime(at, "%Y-%m-%d %H:%M")}
    ~H|<span class="whitespace-nowrap">{@at}</span>|
  end

  @doc """
  What the page says of an assistant's sign-in that could not be ended, which EHOS's API says too
  (`EhosWeb.MeController`).
  """
  @spec assistant_refusal(:forbidden | :not_found) :: String.t()
  def assistant_refusal(:not_found), do: "That sign-in has ended already."
  def assistant_refusal(:forbidden), do: "Sign in to end an AI assistant's sign-in."

  @impl true
  def handle_event("end_assistant_sign_in", %{"id" => id}, socket) when is_binary(id) do
    scope = socket.assigns.current_scope

    case AssistantSignIns.revoke(scope, scope.person.id, id) do
      :ok ->
        {:noreply,
         socket
         |> stream_assistant_sign_ins()
         |> put_flash(:info, "You ended the AI assistant's sign-in.")}

      {:error, :not_found} ->
        {:noreply,
         socket
         |> stream_assistant_sign_ins()
         |> put_flash(:error, assistant_refusal(:not_found))}

      {:error, :forbidden} ->
        {:noreply, put_flash(socket, :error, assistant_refusal(:forbidden))}
    end
  end

  def handle_event("end_assistant_sign_in", _params, socket), do: {:noreply, socket}
end
