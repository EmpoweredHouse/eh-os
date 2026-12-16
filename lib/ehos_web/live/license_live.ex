defmodule EhosWeb.LicenseLive do
  @moduledoc """
  The installation's tab License, at `/installation/license` (D-212): the installation's
  identifier, its state, the license in force with its features and dates, every license it holds,
  and a form that installs a license from a file.

  It needs `ehos.license.manage` at the platform, which only `ehos.administrator` holds. `GET` and
  `POST /api/v1/license` do the same, from the same functions (`Ehos.Licensing`), which check and
  record each decision.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, "ehos.license.manage"

  import EhosWeb.InstallationComponents

  on_mount {EhosWeb.ObjectHooks, :installation}

  alias Ehos.Licensing

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.installation_frame object={@object} active="license" />

      <section id="license" class="space-y-4">
        <p id="license-explained" class="max-w-3xl text-sm">
          A license turns on the Enterprise features that it names. EHOS runs in full without a
          license. EHOS checks each license on this installation, with no connection to
          EmpoweredHouse.
        </p>

        <dl id="license-summary" class="grid max-w-3xl grid-cols-[12rem_1fr] gap-x-4 gap-y-2 text-sm">
          <dt class="text-fg-tertiary">Installation identifier</dt>
          <dd id="license-identifier" class="font-mono break-all">{@reading.identifier}</dd>
          <dt class="text-fg-tertiary">State</dt>
          <dd id="license-state">{state(@reading.state)}</dd>
          <%= if @reading.in_force do %>
            <dt class="text-fg-tertiary">Organization</dt>
            <dd id="license-org">{@reading.in_force.org}</dd>
            <dt class="text-fg-tertiary">Features</dt>
            <dd id="license-features">{features(@reading.in_force.features)}</dd>
            <dt class="text-fg-tertiary">Valid until, UTC</dt>
            <dd id="license-expires">{time(@reading.in_force.expires_at)}</dd>
            <dt class="text-fg-tertiary">Report</dt>
            <dd id="license-report">{report(@reading.in_force.report)}</dd>
          <% end %>
        </dl>

        <.table_card id="licenses" title="Licenses" count={length(@reading.licenses)}>
          <:description>
            The licenses that this installation holds. The license in force is the newest
            Enterprise license whose period includes today, or else the newest Community license.
          </:description>
          <:actions>
            <.button
              id="install-license"
              phx-click={JS.toggle_class("hidden", to: "#install-license-form-section")}
              aria-controls="install-license-form-section"
            >
              Install a license
            </.button>
          </:actions>
          <:form>
            <section id="install-license-form-section" class="hidden space-y-2">
              <p class="text-sm">
                Choose the license file that EmpoweredHouse gave you. EHOS checks it before it
                keeps it. A newer license takes over from an older one when its period starts.
              </p>
              <.form for={%{}} id="install-license-form" phx-change="validate" phx-submit="install">
                <label for={@uploads.license.ref} class="label">License file</label>
                <.live_file_input upload={@uploads.license} class="file-input" />
                <%= for entry <- @uploads.license.entries, error <- upload_errors(@uploads.license, entry) do %>
                  <p id="license-upload-error" class="text-[13px] text-error-ink">
                    {upload_error(error)}
                  </p>
                <% end %>
                <.button id="install-license-submit" variant="primary">Install license</.button>
              </.form>
            </section>
          </:form>
          <:empty>
            <span id="no-licenses">
              No licenses. A license shows here when an administrator installs one.
            </span>
          </:empty>
          <.table id="license-list" rows={@reading.licenses} row_id={&"license-#{&1.jti}"}>
            <:col :let={license} label="Edition">
              {edition(license.edition)}
              <span :if={license.in_force} class="block text-xs text-fg-tertiary">In force</span>
            </:col>
            <:col :let={license} label="Features">{features(license.features)}</:col>
            <:col :let={license} label="From, UTC">{time(license.not_before)}</:col>
            <:col :let={license} label="Until, UTC">{time(license.expires_at)}</:col>
            <:col :let={license} label="Issued, UTC">{time(license.issued_at)}</:col>
          </.table>
        </.table_card>
      </section>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    case Licensing.show(socket.assigns.current_scope) do
      {:ok, reading} ->
        {:ok,
         socket
         |> assign(:reading, reading)
         |> allow_upload(:license,
           accept: :any,
           max_entries: 1,
           max_file_size: Licensing.max_license_bytes()
         )}

      {:error, :forbidden} ->
        {:ok, socket |> put_flash(:error, refusal(:forbidden)) |> redirect(to: ~p"/")}
    end
  end

  @impl true
  def handle_event("validate", _params, socket), do: {:noreply, socket}

  # `path` is the temporary file LiveView wrote the upload to, never a path from the client.
  # sobelow_skip ["Traversal.FileModule"]
  def handle_event("install", _params, socket) do
    case uploaded_entries(socket, :license) do
      {[_ | _], []} ->
        [token] =
          consume_uploaded_entries(socket, :license, fn %{path: path}, _entry ->
            {:ok, path |> File.read!() |> String.trim()}
          end)

        {:noreply, installed(socket, Licensing.install(socket.assigns.current_scope, token))}

      # None chosen, or one refused, as too large, which is cancelled so another can be chosen.
      {_completed, pending} ->
        socket = Enum.reduce(pending, socket, &cancel_upload(&2, :license, &1.ref))
        {:noreply, put_flash(socket, :error, "Choose a license file of at most 16 KB first.")}
    end
  end

  defp installed(socket, {:ok, license}) do
    socket
    |> reread()
    |> put_flash(
      :info,
      "You installed the #{edition(license.edition)} license for #{license.org}."
    )
  end

  defp installed(socket, {:error, reason}), do: put_flash(socket, :error, refusal(reason))

  # A reading refused now, because the person lost the capability, leaves the page as it was.
  defp reread(socket) do
    case Licensing.show(socket.assigns.current_scope) do
      {:ok, reading} -> assign(socket, :reading, reading)
      {:error, :forbidden} -> socket
    end
  end

  defp state(:unregistered), do: "Unregistered. No license is installed."
  defp state(:ce), do: "Community"
  defp state(:ee), do: "Enterprise"

  defp state(:ee_lapsed),
    do: "Community. The Enterprise license has ended, and its features are off."

  defp edition(:ce), do: "Community"
  defp edition(:ee), do: "Enterprise"

  defp features([]), do: "None"
  defp features(features), do: Enum.join(features, ", ")

  defp time(nil), do: "No end"
  defp time(time), do: Calendar.strftime(time, "%Y-%m-%d %H:%M")

  defp report(:none), do: "The license allows no report."
  defp report(1), do: "Every day"
  defp report(days), do: "Every #{days} days"

  defp upload_error(:too_large), do: "The file is larger than 16 KB. A license is smaller."
  defp upload_error(_other), do: "EHOS could not upload the file. Choose it again."

  @doc """
  What the console says of a refused reading or installation, which EHOS's API says too
  (`EhosWeb.LicenseController`).
  """
  @spec refusal(Licensing.refusal()) :: String.t()
  def refusal(:forbidden),
    do:
      "Reading and installing a license needs ehos.license.manage. Ask an administrator of EHOS " <>
        "for the role ehos.administrator."

  def refusal(:malformed),
    do: "This file is not a license. Choose the file that EmpoweredHouse gave you."

  def refusal(reason) when reason in [:typ, :alg, :key_in_header, :claims],
    do: "This file is not a license of EHOS. Choose the file that EmpoweredHouse gave you."

  def refusal(:kid_unknown),
    do:
      "This version of EHOS does not know the key that signed the license. Upgrade EHOS, then " <>
        "install the license again."

  def refusal(:superseded),
    do:
      "The installation holds a later license that replaces this one, so EHOS did not keep it. " <>
        "No action is needed."

  def refusal(:kid_edition),
    do:
      "The key that signed the license does not sign licenses of its edition and report. " <>
        "Ask EmpoweredHouse for a license signed with the right key."

  def refusal(:kid_revoked),
    do:
      "The key that signed the license is revoked. Ask EmpoweredHouse for a license signed with " <>
        "a key in force."

  def refusal(:signature),
    do: "The signature of the license does not match its content. Use the file as you got it."

  def refusal(:iss),
    do: "EmpoweredHouse did not issue this license. Ask EmpoweredHouse for a license."

  def refusal(:sub),
    do:
      "The license is for another installation. Ask EmpoweredHouse for a license for the " <>
        "identifier of this installation."

  def refusal(reason) when reason in [:edition, :features, :report, :exp],
    do: "The license is not valid. Ask EmpoweredHouse for a new license."

  def refusal(:iat),
    do:
      "The license was issued after the time on this installation. Correct the clock of the " <>
        "installation, then install the license again."

  def refusal(:expired),
    do: "The license has ended. Ask EmpoweredHouse for a license for a later period."

  def refusal(:jti_revoked),
    do: "EmpoweredHouse revoked this license. Ask EmpoweredHouse for a new license."
end
