defmodule EhosWeb.PeopleLive do
  @moduledoc """
  The people who can sign in to the console, invited or joined. Inviting, disabling and
  re-enabling them come in step 4, under the same capability.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, "ehos.people.manage"

  alias Ehos.Accounts

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        People
        <:subtitle>Everyone who has been invited to this installation.</:subtitle>
      </.header>

      <.table id="people" rows={@streams.people}>
        <:col :let={{_id, person}} label="Email">{person.email}</:col>
        <:col :let={{_id, person}} label="State">
          {if person.confirmed_at, do: "joined", else: "invited"}
        </:col>
      </.table>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    # EhosWeb.Authorize has let only a holder of ehos.people.manage this far.
    {:ok, people} = Accounts.list_people(socket.assigns.current_scope)
    {:ok, stream(socket, :people, people)}
  end
end
