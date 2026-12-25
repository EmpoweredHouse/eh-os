defmodule EhosWeb.LicenseComponents do
  @moduledoc """
  The off state of an Enterprise feature on its card (D-247): why the feature is off, in the
  words of its refusal (`EhosWeb.EnterpriseRequired`), and what to do, under the head of the card.
  A feature that is off stays on its page and is never hidden, so a person can ask for it, and after
  a lapse its configuration can still be secured or removed (D-212).
  """

  use Phoenix.Component

  use Phoenix.VerifiedRoutes,
    endpoint: EhosWeb.Endpoint,
    router: EhosWeb.Router,
    statics: EhosWeb.static_paths()

  import EhosWeb.CoreComponents, only: [icon: 1, notice: 1]

  alias Ehos.Licensing
  alias EhosWeb.EnterpriseRequired

  @doc """
  The notice of an Enterprise feature that is off, with a lock icon and `id`, and nothing while it
  is on. It goes under the head of the card, and the controls of the card follow it in its inner
  block, which gets the attributes of a control that widens access or adds something: with the
  feature off, `aria-disabled="true"` and `aria-describedby` naming the notice, so the control
  keeps the keyboard's focus and a screen reader reads the reason with it; with the feature on,
  none. A stopped control is a button, never a link, and its event still reaches the LiveView,
  which refuses it through `Ehos.Licensing.require/1`. A control that narrows or protects, such as
  removing what the feature set up, takes none of them.

  `feature` is a direct `Features.<name>()` call, which a Credo check holds.

  ## Examples

      <.enterprise_off
        :let={stop}
        id="idp-sign-in-off"
        feature={Features.idp_sign_in()}
        manages={@manages_license}
      >
        <.button id="add-provider" phx-click="add" {stop}>Add a provider</.button>
        <.button id="remove-provider" phx-click="remove">Remove</.button>
      </.enterprise_off>
  """
  attr :id, :string, required: true
  attr :feature, :any, required: true, doc: "the feature, as `Features.<name>()` gives it"

  attr :manages, :boolean,
    required: true,
    doc:
      "whether the reader holds `ehos.license.manage`, from `Ehos.Licensing.manages?/1` at mount"

  attr :licensing_node, :atom,
    default: nil,
    doc: "the licensing node to read, when not the node's own; a test starts its own"

  slot :inner_block, doc: "the controls of the card, given the attributes of a stopped control"

  @spec enterprise_off(map()) :: Phoenix.LiveView.Rendered.t()
  def enterprise_off(assigns) do
    refused = off(assigns.feature, assigns.licensing_node)

    stop =
      if refused, do: %{"aria-disabled" => "true", "aria-describedby" => assigns.id}, else: %{}

    next = refused && EnterpriseRequired.next(refused.state, assigns.manages)
    assigns = assign(assigns, refused: refused, next: next, stop: stop)

    ~H"""
    <.notice :if={@refused} id={@id} data-feature={@refused.feature} data-state={@refused.state}>
      <p class="flex items-start gap-2">
        <.icon name="hero-lock-closed" class="mt-0.5 size-4 shrink-0 text-fg-muted" />
        <span>
          {EnterpriseRequired.why(@refused)}
          <.next_step :if={@next} text={@next} />
        </span>
      </p>
    </.notice>
    {render_slot(@inner_block, @stop)}
    """
  end

  defp off(feature, nil), do: Licensing.off(feature)
  defp off(feature, node), do: Licensing.off(feature, node)

  # The next step as the refusal writes it, with "License page" as its link and a command in code.
  # Its parts follow each other with no space between them, as the sentence has none.
  attr :text, :string, required: true

  defp next_step(assigns) do
    parts = Regex.split(~r/License page|`[^`]+`/, assigns.text, include_captures: true)
    assigns = assign(assigns, :parts, parts)

    ~H"""
    <.part :for={part <- @parts} part={part} />
    """
  end

  attr :part, :string, required: true

  defp part(%{part: "License page"} = assigns),
    do: ~H|<.link navigate={~p"/installation/license"} class="underline">License page</.link>|

  defp part(%{part: "`" <> _} = assigns),
    do: ~H|<code class="font-mono text-[12.5px] text-fg">{String.trim(@part, "`")}</code>|

  defp part(assigns), do: ~H|{@part}|
end
