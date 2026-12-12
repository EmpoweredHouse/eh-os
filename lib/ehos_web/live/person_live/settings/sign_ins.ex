defmodule EhosWeb.PersonLive.Settings.SignIns do
  @moduledoc """
  Shows the Sign-ins tab of a person's account (`EhosWeb.PersonLive.Settings`, D-223): the
  terminals they signed in with `ehosctl login` (D-89) and, for a person who may open the console,
  their sign-ins from AI assistants (D-214). The person signs out a terminal or ends a sign-in
  here, as EHOS's API does (`EhosWeb.MeController`).
  """

  use EhosWeb, :html

  import Phoenix.LiveView, only: [put_flash: 3, stream: 4]

  alias Ehos.SignIn.{AssistantSignIns, Client, Terminals}

  attr :terminals, :any, required: true, doc: "the stream of the terminals"
  attr :terminal_count, :integer, required: true
  attr :assistant_sign_ins, :any, required: true, doc: "the stream of the AI assistants' sign-ins"
  attr :assistant_count, :integer, required: true
  attr :console?, :boolean, required: true, doc: "whether the person may open the console"

  @doc """
  The cards of the terminals and of the AI assistants. Someone who may not open the console signs
  in no AI assistant, so they get one sentence on how their past sign-ins end.
  """
  @spec sign_ins(map()) :: Phoenix.LiveView.Rendered.t()
  def sign_ins(assigns) do
    ~H"""
    <%!-- D-89: each `ehosctl login`, until it ends; a lost laptop's is signed out here. --%>
    <.table_card id="terminals" title="Terminals" count={@terminal_count}>
      <:description>
        Each <code>ehosctl login</code> stays signed in for up to 7 days, or 3 days without use.
        If you change your password, EHOS signs out all your terminals.
      </:description>
      <:empty>
        <span id="no-terminals">
          No terminals. A terminal shows here when you run <code>ehosctl login</code>.
        </span>
      </:empty>
      <.table id="terminal-list" rows={@terminals} align="middle">
        <:col :let={{_id, terminal}} label="Signed in, UTC">{at(terminal.signed_in_at)}</:col>
        <:col :let={{_id, terminal}} label="Last used, UTC">{at(terminal.last_used_at)}</:col>
        <:col :let={{_id, terminal}} label="Ends by, UTC">{at(terminal.ends_at)}</:col>
        <:action :let={{_id, terminal}}>
          <.button
            id={"sign-out-#{terminal.id}"}
            phx-click="sign_out_terminal"
            phx-value-id={terminal.id}
            data-confirm="Sign out this terminal? Its commands stop within 10 minutes. You can sign in again with ehosctl login."
          >
            Sign out terminal
          </.button>
        </:action>
      </.table>
    </.table_card>

    <%!-- D-214: each sign-in to EHOS from an AI assistant, until it ends; ended here. Only someone
    who may open the console signs one in. Without the console, an assistant renews no sign-in,
    and a password change ends it. --%>
    <.table_card
      :if={@console?}
      id="assistant-sign-ins"
      title="AI assistants"
      count={@assistant_count}
    >
      <:description>
        An AI assistant stays signed in for up to 7 days, or up to 1 day without use.
        Each sign-in reaches one environment.
        If you change your password, EHOS also ends your sign-ins from AI assistants.
      </:description>
      <:empty>
        <span id="no-assistant-sign-ins">
          No AI assistants. An AI assistant shows here when you sign in to EHOS from it.
        </span>
      </:empty>
      <.table id="assistant-sign-in-list" rows={@assistant_sign_ins} align="middle">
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
      </.table>
    </.table_card>

    <p :if={!@console?} id="assistant-sign-ins-ended-by-password" class="text-sm">
      To end the sign-ins of your AI assistants, change your password.
    </p>
    """
  end

  @doc """
  Streams the person's terminals and, for a person who may open the console, their AI assistants'
  sign-ins, with the count of each.
  """
  @spec read(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def read(socket) do
    scope = socket.assigns.current_scope
    terminals = Terminals.list(scope, scope.person.id)

    assistants =
      if socket.assigns.console?, do: AssistantSignIns.list(scope, scope.person.id), else: []

    socket
    |> assign(terminal_count: length(terminals))
    |> assign(assistant_count: length(assistants))
    |> stream(:terminals, terminals, reset: true)
    |> stream(:assistant_sign_ins, assistants, reset: true)
  end

  @doc "Signs out the person's terminal `id`, and says so."
  @spec sign_out_terminal(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def sign_out_terminal(socket, id) do
    scope = socket.assigns.current_scope

    case Terminals.revoke(scope, scope.person.id, id) do
      :ok -> socket |> read() |> put_flash(:info, "You signed out the terminal.")
      {:error, :not_found} -> socket |> read() |> put_flash(:error, terminal_refusal(:not_found))
      {:error, :forbidden} -> put_flash(socket, :error, terminal_refusal(:forbidden))
    end
  end

  @doc "Ends the person's sign-in `id` from an AI assistant, and says so."
  @spec end_assistant_sign_in(Phoenix.LiveView.Socket.t(), String.t()) ::
          Phoenix.LiveView.Socket.t()
  def end_assistant_sign_in(socket, id) do
    scope = socket.assigns.current_scope

    case AssistantSignIns.revoke(scope, scope.person.id, id) do
      :ok ->
        socket |> read() |> put_flash(:info, "You ended the AI assistant's sign-in.")

      {:error, :not_found} ->
        socket |> read() |> put_flash(:error, assistant_refusal(:not_found))

      {:error, :forbidden} ->
        put_flash(socket, :error, assistant_refusal(:forbidden))
    end
  end

  @doc """
  What the tab says of a terminal's sign-out refused, which EHOS's API says too
  (`EhosWeb.MeController`, #375).
  """
  @spec terminal_refusal(:forbidden | :not_found) :: String.t()
  def terminal_refusal(:not_found), do: "That terminal is signed out already."
  def terminal_refusal(:forbidden), do: "Sign in to sign a terminal out."

  @doc """
  What the tab says of an assistant's sign-in that could not be ended, which EHOS's API says too
  (`EhosWeb.MeController`).
  """
  @spec assistant_refusal(:forbidden | :not_found) :: String.t()
  def assistant_refusal(:not_found), do: "That sign-in has ended already."
  def assistant_refusal(:forbidden), do: "Sign in to end an AI assistant's sign-in."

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
end
