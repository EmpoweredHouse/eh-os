defmodule EhosWeb.CredentialsLive do
  @moduledoc """
  Issues the signed-in person a credential (D-33): for one application in one environment, which
  the application verifies on its own, or for EHOS's API.

  It needs no capability: a credential is always for the viewer, and carries only what the roles
  bound to them grant. The choices are EHOS's API and every application × environment where a
  role of the application is bound to the viewer. Where none of those roles grants anything any
  more, issuance is refused and recorded (FM-16). The credential is shown once and never stored.
  """

  use EhosWeb, :live_view

  import EhosWeb.CapabilityComponents

  alias Ehos.Applications
  alias Ehos.Credentials

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.header>
        Credentials
        <:subtitle>
          A credential proves who you are to an application, or to EHOS's API, and carries what
          your roles there grant. It lasts ten minutes; ask for a new one when it expires.
        </:subtitle>
      </.header>

      <.form for={@form} id="credential-form" phx-submit="issue">
        <.input field={@form[:audience]} type="select" label="For" options={@options} />
        <.button id="issue-credential" phx-disable-with="Issuing...">Issue a credential</.button>
      </.form>

      <section :if={@issued} id="issued-credential" class="space-y-2">
        <h2 class="text-base font-medium tracking-[-0.012em] text-fg">
          For <span id="issued-audience">{@issued.audience}</span>, until
          <time id="issued-expires-at" datetime={DateTime.to_iso8601(@issued.expires_at)}>
            {Calendar.strftime(@issued.expires_at, "%H:%M:%S UTC")}
          </time>
        </h2>
        <div :if={@issued.capabilities != []} id="issued-capabilities" class="text-sm">
          It carries: <.capability_list names={@issued.capabilities} capabilities={@described} />
        </div>
        <p class="text-sm">Copy it now: it is not shown again.</p>
        <textarea id="issued-token" readonly rows="6" class="textarea w-full font-mono text-xs">{@issued.token}</textarea>
      </section>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    audiences = Credentials.audiences(socket.assigns.current_scope)

    {:ok,
     socket
     |> assign(:options, for({label, audience} <- audiences, do: {label, encode(audience)}))
     |> assign(:form, to_form(%{"audience" => "ehos"}, as: :credential))
     |> assign(:issued, nil)
     |> assign(:described, %{})}
  end

  @impl true
  def handle_event("issue", %{"credential" => %{"audience" => audience}}, socket)
      when is_binary(audience) do
    case Credentials.issue(socket.assigns.current_scope, decode(audience)) do
      {:ok, issued} ->
        {:noreply,
         socket
         |> clear_flash()
         |> assign(:form, to_form(%{"audience" => audience}, as: :credential))
         |> assign(:issued, issued)
         |> assign(:described, described(decode(audience)))}

      {:error, reason} ->
        {:noreply, socket |> assign(:issued, nil) |> put_flash(:error, message(reason))}
    end
  end

  # An event that names no audience, or one that is not a string, which the form never sends, is
  # refused and recorded as one that names nothing (D-39).
  def handle_event("issue", _params, socket),
    do: handle_event("issue", %{"credential" => %{"audience" => ""}}, socket)

  defp message(:no_capability),
    do: "No role bound to you there grants a capability, so no credential was issued."

  defp message(:unknown_audience), do: "That application or environment does not exist."
  defp message(:forbidden), do: "Sign in to receive a credential."

  # What the capabilities a credential carries are, read from the version in force; EHOS's own
  # carries none.
  defp described({:application, application_id, environment_id}),
    do: Applications.capabilities_in_force(application_id, environment_id)

  defp described(_ehos), do: %{}

  defp encode(:ehos), do: "ehos"

  defp encode({:application, application_id, environment_id}),
    do: "#{application_id}:#{environment_id}"

  # The value comes from the page, so it may name nothing; issuance refuses what it cannot find.
  defp decode("ehos"), do: :ehos

  defp decode(value) do
    case String.split(value, ":", parts: 2) do
      [application_id, environment_id] -> {:application, application_id, environment_id}
      _other -> value
    end
  end
end
