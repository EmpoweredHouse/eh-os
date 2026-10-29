defmodule EhosWeb.WaitingPromotionsLive do
  @moduledoc """
  The promotions waiting for the signed-in person's approval (D-105), at `/promotions`, for whoever
  holds `ehos.release.approve` anywhere: a process owner holds nothing else, so the applications'
  list does not lead them there. Each links to its review on the application's promotions page
  (`EhosWeb.PromotionsLive`). The menu calls it Approvals, for what it holds; when it holds
  nothing, it says where promotions are asked for and listed, linked for whoever may open the
  applications (#1095).
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: "ehos.release.approve", scope: :anywhere

  alias Ehos.Promotions

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        Promotions waiting for you
        <:subtitle>
          Candidates tried in an ephemeral environment and asked to reach production, which you may
          approve or refuse as their application's process owner or an administrator. Approving one
          that changes who may do what also takes one who may register the application. With four
          eyes, whoever deployed a candidate or asked for its promotion does not approve it.
          <.docs_link path="architecture/operation/promotion.md">Promotion to production</.docs_link>
        </:subtitle>
      </.header>

      <.table
        id="waiting-promotions"
        rows={@waiting}
        row_id={&"waiting-#{&1.id}"}
      >
        <:col :let={promotion} label="Application">{promotion.application.name}</:col>
        <:col :let={promotion} label="To">{promotion.environment.name}</:col>
        <:col :let={promotion} label="From">{promotion.candidate.environment.name}</:col>
        <:col :let={promotion} label="Asked">
          {Calendar.strftime(promotion.inserted_at, "%Y-%m-%d %H:%M UTC")}
        </:col>
        <:col :let={promotion} label="">
          <.link
            id={"open-#{promotion.id}"}
            navigate={~p"/applications/#{promotion.application.name}/promotions/#{promotion.id}"}
            class="underline"
          >
            Review
          </.link>
        </:col>
        <:empty>
          <span id="nothing-waiting">Nothing waits for your approval.</span>
          <span :if={@applications?} id="where-promotions-are">
            Promotions are asked for, and all of them listed, on each application's page, under
            Candidates and promotions:
            <.link id="to-applications" navigate={~p"/applications"} class="underline">
              Applications
            </.link>
          </span>
          <span :if={not @applications?} id="where-promotions-are">
            When someone asks to promote a candidate you may approve, it is listed here.
          </span>
        </:empty>
      </.table>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    {:ok,
     socket
     |> assign(:page_title, "Approvals")
     |> assign(:waiting, Promotions.waiting(scope))
     |> assign(
       :applications?,
       EhosWeb.Authorize.permits?(scope.person, EhosWeb.ApplicationsLive.__authorize__())
     )}
  end
end
