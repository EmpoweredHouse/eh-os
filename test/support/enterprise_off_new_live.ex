defmodule EhosWeb.EnterpriseOffNewLive do
  @moduledoc """
  A page that only tests have, which only an action that adds something leads to, as the form of a
  new identity provider would be (D-247): its `mount` refuses while the example feature `sso` is
  off, so an address typed by hand changes nothing either. It goes back to the console's home with
  the refusal's sentence. Its session names the person (`"person_id"`) and the licensing node
  (`"node"`).
  """

  use Boundary, top_level?: true, check: [out: false]
  use EhosWeb, :live_view

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.ExampleFeature
  alias Ehos.Licensing
  alias EhosWeb.EnterpriseRequired

  @impl Phoenix.LiveView
  def mount(_params, %{"person_id" => id, "node" => node}, socket) do
    scope = id |> Accounts.get_person!() |> Scope.for_person()

    case Licensing.require(ExampleFeature.feature("sso"), node) do
      :ok ->
        {:ok, socket}

      {:error, {:enterprise_required, refused}, _entry} ->
        sentence = EnterpriseRequired.sentence(refused, Licensing.manages?(scope))
        {:ok, socket |> put_flash(:error, sentence) |> redirect(to: ~p"/")}
    end
  end

  @impl Phoenix.LiveView
  def render(assigns) do
    ~H"""
    <form id="new-provider-form"></form>
    """
  end
end
