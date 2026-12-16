defmodule EhosWeb.LicenseLive do
  @moduledoc """
  The installation's tab License, at `/installation/license` (D-212): the installation's
  identifier, its state, the license in force with its features and dates, every license it holds,
  and a form that installs a license from a file; and the license server: "Register", which shows
  the code to enter there, "Check now", which sends the report, whether the full report or its
  minimum is sent, and the last report exactly as it was sent, with how it ended.

  It needs `ehos.license.manage` at the platform, which only `ehos.administrator` holds. `GET` and
  `POST /api/v1/license`, and the `register`, `refresh` and `report` routes under it, do the same,
  from the same functions (`Ehos.Licensing`), which check and record each decision.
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

        <section id="license-server" class="max-w-3xl space-y-3 text-sm">
          <h2 class="text-base font-semibold">License server</h2>
          <%= if @reading.server do %>
            <p id="license-server-address">
              This installation registers with <span class="font-mono">{@reading.server}</span>
              and sends its report there. If the license server does not answer, the licenses
              that the installation holds stay in force.
            </p>
            <div class="flex flex-wrap gap-2">
              <.button id="register-license" phx-click="register">
                Register the installation
              </.button>
              <.button :if={@reading.in_force} id="check-license" phx-click="refresh">
                Check now
              </.button>
            </div>
          <% else %>
            <p id="license-server-off">
              This installation makes no call to a license server. Install each license from its
              file.
            </p>
          <% end %>

          <div :if={@reading.registration} id="license-registration">
            <%= case @reading.registration.state do %>
              <% :pending -> %>
                <p>
                  Open
                  <a
                    id="license-verification"
                    class="link"
                    href={
                      @reading.registration.verification_uri_complete ||
                        @reading.registration.verification_uri
                    }
                    target="_blank"
                    rel="noopener"
                  >
                    {@reading.registration.verification_uri}
                  </a>
                  and enter the code <strong id="license-user-code" class="font-mono">
                    {@reading.registration.user_code}
                  </strong>. Compare the installation identifier on that page with the one above.
                  The code ends at {time(@reading.registration.expires_at)} UTC.
                </p>
              <% state -> %>
                <p id="license-registration-ended">{registration(state)}</p>
            <% end %>
          </div>

          <div id="license-report-state" class="space-y-2">
            <p id="license-report-extent">{extent(@reading.report.full)}</p>
            <.button
              id="toggle-report"
              phx-click="report"
              phx-value-full={to_string(not @reading.report.full)}
            >
              {if(@reading.report.full, do: "Send only the minimum", else: "Send the full report")}
            </.button>
            <p :if={@reading.report.next_at} id="license-report-next">
              The next report is due at {time(@reading.report.next_at)} UTC.
            </p>
            <%= if @reading.report.last do %>
              <p id="license-report-last">
                EHOS sent the last report at {time(@reading.report.last.sent_at)} UTC. {result(
                  @reading.report.last.result
                )}
              </p>
              <p>The last report, exactly as EHOS sent it:</p>
              <pre
                id="license-report-body"
                class="whitespace-pre-wrap break-all rounded bg-bg-secondary p-2 font-mono text-xs"
              >{@reading.report.last.body}</pre>
              <p>Its content:</p>
              <pre
                id="license-report-claims"
                class="whitespace-pre-wrap break-all rounded bg-bg-secondary p-2 font-mono text-xs"
              >{claims(@reading.report.last.body)}</pre>
            <% else %>
              <p id="license-report-none">EHOS has sent no report.</p>
            <% end %>
          </div>
        </section>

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
         |> assign(reading: reading, reread: nil)
         |> rereads()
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

  def handle_event("register", _params, socket) do
    case Licensing.register(socket.assigns.current_scope) do
      {:ok, _registration} ->
        {:noreply,
         socket
         |> reread()
         |> rereads()
         |> put_flash(:info, "Open the address of the license server and enter the code.")}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, refusal(reason))}
    end
  end

  def handle_event("refresh", _params, socket) do
    case Licensing.refresh(socket.assigns.current_scope) do
      {:ok, reading} ->
        {:noreply,
         socket
         |> assign(:reading, reading)
         |> put_flash(:info, "EHOS sent the report, and the license server answered.")}

      {:error, reason} ->
        {:noreply, socket |> reread() |> put_flash(:error, refusal(reason))}
    end
  end

  def handle_event("report", %{"full" => full}, socket) do
    case Licensing.set_report(socket.assigns.current_scope, full == "true") do
      {:ok, _report} ->
        {:noreply, socket |> reread() |> put_flash(:info, reported(full == "true"))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, refusal(reason))}
    end
  end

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

  # While a registration waits for its code, the page reads again every few seconds: the license
  # may come through any node. One reread is scheduled at a time, however often a person clicks.
  # A person who lost `ehos.license.manage` meanwhile leaves the page, as on mount.
  @impl true
  def handle_info(:reread, socket) do
    socket = assign(socket, :reread, nil)

    case Licensing.show(socket.assigns.current_scope) do
      {:ok, reading} ->
        {:noreply, socket |> assign(:reading, reading) |> rereads()}

      {:error, :forbidden} ->
        {:noreply, socket |> put_flash(:error, refusal(:forbidden)) |> redirect(to: ~p"/")}
    end
  end

  defp rereads(%{assigns: %{reread: nil}} = socket) do
    pending? = match?(%{state: :pending}, socket.assigns.reading.registration)

    if pending? and connected?(socket),
      do: assign(socket, :reread, Process.send_after(self(), :reread, 5_000)),
      else: socket
  end

  defp rereads(socket), do: socket

  defp reported(true), do: "EHOS sends the full report from now on."
  defp reported(false), do: "EHOS sends only the minimum of the report from now on."

  defp extent(true),
    do:
      "EHOS sends the full report: the license, the version of EHOS, the number of " <>
        "applications, utility services and environments, and the Enterprise features in use."

  defp extent(false),
    do: "EHOS sends only the minimum of the report: the license and the version of EHOS."

  defp registration(:registered), do: "The installation is registered."

  defp registration(:denied),
    do:
      "A person refused the registration on the license server. Register again to get a new code."

  defp registration(:expired),
    do: "The code ended before someone entered it. Register again to get a new code."

  defp registration(:failed),
    do:
      "The license server refused the registration, or sent a license that EHOS refused. " <>
        "Register again."

  # The report's claims, as the license server reads them; the body above is what was sent.
  defp claims(body) do
    body |> JOSE.JWS.peek_payload() |> Jason.decode!() |> Jason.encode!(pretty: true)
  rescue
    _ -> ""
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
  @spec refusal(Licensing.refusal() | Licensing.call_refusal() | :invalid_report) :: String.t()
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

  def refusal(:off),
    do:
      "This installation has no address of the license server, so it makes no call to it. " <>
        "Set governance.license.serverUrl in the chart, or install a license from its file."

  def refusal(:unregistered),
    do:
      "This installation holds no license, so it sends no report. Register the installation first."

  def refusal(:no_report),
    do:
      "The license in force allows no report, so EHOS sends none. Install a new license from " <>
        "its file to change it."

  def refusal(:upgrade),
    do: "An upgrade of EHOS is in progress. Try again when the upgrade is done."

  def refusal(:invalid_report),
    do: "Say \"on\" to send the full report, or \"off\" to send only its minimum."

  def refusal({:license_server, error}),
    do: "The license server did not answer as expected: #{call_error(error)} " <> held()

  @doc "What the console says of how a call to the license server ended, by its result."
  @spec result(String.t()) :: String.t()
  def result("ok"), do: "The license server answered."
  def result("timeout"), do: call_error(:timeout)
  def result("too_large"), do: call_error(:too_large)
  def result("unreachable"), do: call_error(:unreachable)
  def result("malformed"), do: call_error(:malformed)
  def result("status_" <> status), do: "The license server answered with HTTP status #{status}."
  def result(code), do: call_error({:refused, code})

  defp call_error(:timeout), do: "The license server gave no answer within 10 seconds."
  defp call_error(:too_large), do: "The answer of the license server was larger than 1 MiB."

  defp call_error(:unreachable),
    do: "EHOS could not connect to the license server. Check the egress proxy and the address."

  defp call_error(:malformed),
    do: "The answer of the license server was not in the form that EHOS expects."

  defp call_error({:status, status}),
    do: "The license server answered with HTTP status #{status}."

  defp call_error({:refused, "invalid_audience"}),
    do: "The license server refused the report, because it is addressed to another server."

  defp call_error({:refused, "stale_report"}),
    do: "The license server refused the report, because the clock of the installation is wrong."

  defp call_error({:refused, "invalid_signature"}),
    do: "The license server refused the signature of the installation."

  defp call_error({:refused, "unknown_installation"}),
    do: "The license server does not know this installation. Register the installation again."

  defp call_error({:refused, "replayed_report"}),
    do: "The license server refused the report, because it received the report before."

  defp call_error({:refused, code}), do: "The license server refused the call (#{code})."

  defp held, do: "The licenses that the installation holds stay in force."
end
