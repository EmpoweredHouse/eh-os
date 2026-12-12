defmodule EhosWeb.CredentialsLive do
  @moduledoc """
  Issues the signed-in person a credential (D-33): for one application in one environment, which
  the application verifies on its own, or for EHOS's API. It is the Credentials tab of their
  account (D-223).

  It needs no capability: a credential is always for the viewer, and carries only what the roles
  bound to them grant. The choices are EHOS's API and every application × environment where a
  role of the application is bound to the viewer. Where none of those roles grants anything any
  more, issuance is refused and recorded (FM-16). The credential is shown once and never stored.
  """

  use EhosWeb, :live_view

  on_mount {EhosWeb.ObjectHooks, :account}

  import EhosWeb.AccountComponents
  import EhosWeb.CapabilityComponents

  alias Ehos.Credentials
  alias EhosWeb.Forms

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.account_frame object={@object} email={@current_scope.person.email} active="credentials" />

      <div class="space-y-3 rounded-lg border border-line-faint bg-surface-1 px-4 py-4">
        <div>
          <h2 class="text-base font-medium tracking-[-0.012em] text-fg">Issue a credential</h2>
          <p id="credentials-explained" class="mt-0.5 text-sm text-fg-secondary">
            A credential proves who you are to an application or to the API of EHOS. It carries what
            your roles there grant. A credential expires after 10 minutes. Then issue a new one.
            <.docs_link path="architecture/authority/credentials-and-keys.md">
              Credentials and keys
            </.docs_link>
          </p>
        </div>
        <.form for={@form} id="credential-form" phx-submit="issue" class="max-w-md">
          <.input field={@form[:audience]} type="select" label="For" options={@options} />
          <.button id="issue-credential" phx-disable-with="Issuing...">Issue credential</.button>
        </.form>
      </div>

      <.section :if={@issued} id="issued-credential" title="Your credential">
        <:description>
          For <span id="issued-audience">{@issued.audience}</span>, until <time
            id="issued-expires-at"
            datetime={DateTime.to_iso8601(@issued.expires_at)}
          >{Calendar.strftime(@issued.expires_at, "%H:%M:%S UTC")}</time>, with what your roles
          there grant. Copy the credential now. EHOS does not show it again.
        </:description>
        <div :if={@issued.capabilities != []} id="issued-capabilities" class="text-sm">
          It carries:
          <.capability_list names={@issued.capabilities} capabilities={@issued.described} />
        </div>
        <textarea id="issued-token" readonly rows="6" class="textarea w-full font-mono text-xs">{@issued.token}</textarea>
      </.section>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    audiences = Credentials.audiences(socket.assigns.current_scope)

    {:ok,
     socket
     |> assign(:options, for({label, audience} <- audiences, do: {label, encode(audience)}))
     |> assign(:form, credential_form("ehos"))
     |> assign(:issued, nil)
     |> assign(:page_title, "Credentials")}
  end

  @impl true
  def handle_event("issue", %{"credential" => %{"audience" => audience}}, socket)
      when is_binary(audience) do
    case Credentials.issue(socket.assigns.current_scope, decode(audience)) do
      {:ok, issued} ->
        {:noreply,
         socket
         |> clear_flash()
         |> assign(:form, credential_form(audience))
         |> assign(:issued, issued)}

      # A choice that names nothing is said under the choice.
      {:error, :unknown_audience} ->
        {:noreply,
         socket
         |> assign(:issued, nil)
         |> assign(:form, credential_form(audience, audience: message(:unknown_audience)))}

      {:error, reason} ->
        {:noreply, socket |> assign(:issued, nil) |> put_flash(:error, message(reason))}
    end
  end

  # An event that names no audience, or one that is not a string, which the form never sends, is
  # refused and recorded as one that names nothing (D-39).
  def handle_event("issue", _params, socket),
    do: handle_event("issue", %{"credential" => %{"audience" => ""}}, socket)

  defp credential_form(audience, errors \\ []),
    do:
      Forms.form(%{audience: :string}, %{"audience" => audience}, as: :credential, errors: errors)

  defp message(:no_capability),
    do:
      "EHOS did not issue a credential. No role that you hold there grants a capability. Ask a person who manages role bindings for a role."

  defp message(:unknown_audience),
    do:
      "EHOS did not issue a credential. That application or environment does not exist. Choose another one."

  # D-131: the console was closed to them since the page was opened.
  defp message(:missing_capability),
    do: "EHOS did not issue a credential. Your account no longer has access to EHOS itself."

  defp message(:forbidden), do: "Sign in to receive a credential."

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
