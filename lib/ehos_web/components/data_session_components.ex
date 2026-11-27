defmodule EhosWeb.DataSessionComponents do
  @moduledoc """
  Shows open data sessions as the console lists them (D-116, D-171), on an environment's tab of an
  application's page and on a person's own page, each with "End data session"; and the sentences
  of an end. A refusal is said in the API's sentence (`EhosWeb.DataSessionController.message/3`).
  """

  use EhosWeb, :html

  alias Ehos.Accounts.Scope
  alias Ehos.DataAccess.Session
  alias Ehos.Principals
  alias EhosWeb.ApplicationLive.Format
  alias EhosWeb.DataSessionController

  @taken "EHOS takes away the access of its database role to the data and closes its connections."

  attr :id, :string, required: true
  attr :sessions, :list, required: true
  attr :viewer_id, :string, required: true, doc: "the reader's id: their own session is \"your\""

  attr :people, :map,
    default: nil,
    doc: "each person's label by id, for the column of who opened each session; nil leaves it out"

  attr :where?, :boolean,
    default: false,
    doc: "whether each row names its application and environment, which must be preloaded"

  slot :empty, required: true

  @doc """
  The sessions, newest first as they are given, each with its level, its state, its database role,
  when it opened and when it ends, and "End data session", which sends `end_data_session` with its
  id. Every session listed is one the reader may end, as `Ehos.DataAccess` lists them. A session
  whose role binding sets its end says so, and who can extend the role binding (D-203).
  """
  @spec data_sessions(map()) :: Phoenix.LiveView.Rendered.t()
  def data_sessions(assigns) do
    ~H"""
    <.table id={@id} rows={@sessions} row_id={&"data-session-#{&1.id}"} align="middle">
      <:col :let={session} :if={@people} label="Person">{person(@people, session)}</:col>
      <:col :let={session} :if={@where?} label="Application">
        <div class="font-mono">{session.application.name}</div>
        <div class="font-mono text-xs text-fg-tertiary">{session.environment.name}</div>
      </:col>
      <:col :let={session} label="Access">
        <.badge id={"data-session-level-#{session.id}"} kind={level_kind(session.level)}>
          {level(session.level)}
        </.badge>
      </:col>
      <:col :let={session} label="State">
        <span id={"data-session-state-#{session.id}"}>{state(session)}</span>
      </:col>
      <:col :let={session} label="Database role">
        <span class="font-mono text-xs">{session.role}</span>
      </:col>
      <:col :let={session} label="Opened">
        <span class="whitespace-nowrap">{Format.at(session.opened_at)}</span>
      </:col>
      <:col :let={session} label="Ends">
        <span class="whitespace-nowrap">{Format.at(session.expires_at)}</span>
        <span
          :if={session.ends_with_role_binding}
          id={"data-session-binding-ends-#{session.id}"}
          class="block max-w-64 text-xs text-fg-tertiary"
        >
          It ends with its role binding. If a person who manages role bindings there extends the
          role binding, a new data session can last longer.
        </span>
      </:col>
      <:col :let={session} label="">
        <.button
          id={"end-data-session-#{session.id}"}
          class="btn btn-secondary btn-sm whitespace-nowrap"
          phx-click="end_data_session"
          phx-value-id={session.id}
          data-confirm={confirmation(@people, @viewer_id, session)}
        >
          End data session
        </.button>
      </:col>
      <:empty>{render_slot(@empty)}</:empty>
    </.table>
    """
  end

  @doc "What the console says once `scope` ended `session`: their own, or someone else's."
  @spec ended(Session.t(), Scope.t()) :: String.t()
  def ended(%Session{person_id: id} = session, %Scope{person: %{id: id}}),
    do: "You ended your data session #{session.role}. " <> @taken

  def ended(%Session{} = session, %Scope{}) do
    people = Principals.labels([session.person_id])

    "You ended the data session #{session.role} of #{person(people, session)}. " <> @taken
  end

  @doc "What the console says when ending a session is refused: the API's sentence."
  @spec refused(Ehos.DataAccess.refusal()) :: String.t()
  def refused(reason), do: DataSessionController.message(reason, nil, nil)

  defp person(people, %Session{person_id: id}) do
    case people do
      %{^id => %{label: label}} -> label
      _unknown -> "Unknown person"
    end
  end

  defp level(:read), do: "Read"
  defp level(:write), do: "Write"

  defp level_kind(:write), do: :accent
  defp level_kind(:read), do: :neutral

  defp state(session) do
    case Session.state(session) do
      :opening -> "Opening"
      :open -> "Open"
      :ended -> "Ended"
    end
  end

  defp confirmation(_people, viewer_id, %Session{person_id: viewer_id} = session),
    do:
      "End your data session #{session.role}? " <>
        @taken <> " To reach the data again, open a new data session."

  defp confirmation(people, _viewer_id, session),
    do:
      "End the data session #{session.role} of #{person(people, session)}? " <>
        @taken <> " To reach the data again, the person opens a new data session."
end
