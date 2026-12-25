defmodule EhosWeb.EnterpriseOffLive do
  @moduledoc """
  A card that only tests have, for the example feature `sso` (D-247): `<.enterprise_off>` under
  its head, a button and a form that add something, stopped while the feature is off, and a button
  that removes, which no license stops. Adding decides as a feature's action does, with the
  capability first, `Ehos.Licensing.require/2` after it and `bounded: true`, and says a refusal's
  sentence. Its session names the person (`"person_id"`) and the licensing node (`"node"`).
  """

  use Boundary, top_level?: true, check: [out: false]
  use EhosWeb, :live_view

  import EhosWeb.LicenseComponents

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.ExampleFeature
  alias Ehos.Licensing
  alias EhosWeb.EnterpriseRequired

  # One a person can hold without `ehos.license.manage`, so both next steps can be read.
  @capability "ehos.people.read"

  @impl Phoenix.LiveView
  def mount(_params, %{"person_id" => id, "node" => node}, socket) do
    scope = id |> Accounts.get_person!() |> Scope.for_person()

    {:ok,
     assign(socket,
       current_scope: scope,
       node: node,
       manages: Licensing.manages?(scope),
       added: 0,
       removed: 0,
       refusal: nil
     )}
  end

  @impl Phoenix.LiveView
  def render(assigns) do
    ~H"""
    <section id="example-card" class="space-y-4 p-6">
      <h2 class="text-base font-medium text-fg">Sign-in through the company's identity provider</h2>
      <.enterprise_off
        :let={stop}
        id="sso-off"
        feature={ExampleFeature.feature("sso")}
        manages={@manages}
        licensing_node={@node}
      >
        <div class="flex flex-wrap items-center gap-2">
          <.button id="add-button" variant="primary" phx-click="add" {stop}>Add a provider</.button>
          <.form for={%{}} as={:provider} id="add-form" phx-submit="add" class="flex gap-2">
            <input name="provider[name]" class="input input-sm" aria-label="Name" />
            <.button id="add-submit" {stop}>Add</.button>
          </.form>
          <.button id="remove-button" variant="danger" phx-click="remove">Remove</.button>
        </div>
      </.enterprise_off>
      <p id="added">{@added}</p>
      <p id="removed">{@removed}</p>
      <p :if={@refusal} id="refusal">{@refusal}</p>
    </section>
    """
  end

  @impl Phoenix.LiveView
  def handle_event("add", _params, socket) do
    %{current_scope: scope, node: node, manages: manages} = socket.assigns

    decided =
      Audit.decide(
        scope,
        "license.install",
        [capability: @capability, scope: :platform],
        fn -> decide(scope, node) end,
        bounded: true
      )

    case decided do
      {:ok, :added} ->
        {:noreply, update(socket, :added, &(&1 + 1))}

      {:error, {:enterprise_required, refused}} ->
        {:noreply, assign(socket, :refusal, EnterpriseRequired.sentence(refused, manages))}
    end
  end

  def handle_event("remove", _params, socket),
    do: {:noreply, update(socket, :removed, &(&1 + 1))}

  defp decide(scope, node) do
    with :ok <- may(scope),
         :ok <- Licensing.require(ExampleFeature.feature("sso"), node) do
      {:ok, :added, []}
    end
  end

  defp may(scope) do
    if Authority.allowed?(scope.person, @capability, :platform),
      do: :ok,
      else: {:error, :missing_capability}
  end
end
