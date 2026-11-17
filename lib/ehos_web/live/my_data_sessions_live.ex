defmodule EhosWeb.MyDataSessionsLive do
  @moduledoc """
  Shows the signed-in person's own open data sessions, in every application and environment, and
  ends one (D-116, D-171). It needs no capability: it shows only what is the viewer's, as
  `Ehos.DataAccess.mine/1` lists it, and ending one decides as the API's end does.
  """

  use EhosWeb, :live_view

  import EhosWeb.DataSessionComponents

  alias Ehos.DataAccess

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        My data sessions
        <:subtitle>
          This page lists your open data sessions on the databases of applications. A data session gives you a database role of your own until it ends. If you end a session here, EHOS takes away the access of its database role to the data and closes its connections.
          <.docs_link path="architecture/operation/data-sessions.md">Data sessions</.docs_link>
        </:subtitle>
      </.header>

      <.data_sessions
        id="my-data-sessions"
        sessions={@sessions}
        viewer_id={@current_scope.person.id}
        where?
      >
        <:empty>
          <span id="no-my-data-sessions">
            No open data sessions. A data session shows here from when you open it until it ends.
          </span>
        </:empty>
      </.data_sessions>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket), do: {:ok, assign(socket, :sessions, [])}

  # Read whenever the page is shown, and again after an end.
  @impl true
  def handle_params(_params, _uri, socket), do: {:noreply, read(socket)}

  @impl true
  def handle_event("end_data_session", %{} = params, socket) do
    scope = socket.assigns.current_scope

    socket =
      case DataAccess.end_session(scope, params["id"]) do
        {:ok, session} -> put_flash(socket, :info, ended(session, scope))
        {:error, reason} -> put_flash(socket, :error, refused(reason))
      end

    {:noreply, read(socket)}
  end

  def handle_event("end_data_session", _params, socket), do: {:noreply, socket}

  defp read(socket), do: assign(socket, :sessions, DataAccess.mine(socket.assigns.current_scope))
end
