defmodule EhosWeb.LicenseLive do
  @moduledoc """
  The installation's tab License, at `/installation/license` (D-212): the installation's
  identifier, its state, the license in force with its features and dates, then every license it
  holds, with a form that installs a license from a file; the license server: "Register", which
  shows the code to enter there, while no license is in force, and that the installation is
  registered once one is; Enterprise (D-251), set apart as the next step under a Community license:
  the state of the installation's request as a timeline, with the times EmpoweredHouse promises,
  and a form that asks for Enterprise while no request is open. Last, closed under "Advanced", what
  a person seldom needs: "Check now", which sends the report, "Register again", whether the full
  report or its minimum is sent, and the last report exactly as it was sent, with how it ended.

  It needs `ehos.license.manage` at the platform, which only `ehos.administrator` holds. `GET` and
  `POST /api/v1/license`, and the `register`, `refresh`, `report` and `enterprise-request` routes
  under it, do the same,
  from the same functions (`Ehos.Licensing`), which check and record each decision.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, "ehos.license.manage"

  import EhosWeb.InstallationComponents

  on_mount {EhosWeb.ObjectHooks, :installation}

  alias Ehos.Licensing
  alias EhosWeb.Forms

  @enterprise_fields %{legal_name: :string, country: :string, contact: :string}
  @enterprise_refusals [:invalid_legal_name, :invalid_country, :invalid_contact]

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

        <section id="license-server" class="max-w-3xl space-y-3 text-sm">
          <h2 class="text-base font-semibold">License server</h2>
          <%= if @reading.server do %>
            <p id="license-server-address">
              This installation registers with <span class="font-mono">{@reading.server}</span>
              and sends its report there. If the license server does not answer, the licenses
              that the installation holds stay in force.
            </p>
            <p :if={@reading.in_force} id="license-registered" class="flex items-center gap-2">
              <.icon name="hero-check-circle" class="size-5 text-accent-ink" />
              {registered(@reading.registration)}
            </p>
            <.button
              :if={!@reading.in_force}
              id="register-license"
              variant="primary"
              phx-click="register"
            >
              Register the installation
            </.button>
          <% else %>
            <p id="license-server-off">
              This installation makes no call to a license server. Install each license from its
              file.
            </p>
          <% end %>

          <div :if={registration_shown?(@reading, @registered_again)} id="license-registration">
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
        </section>

        <section
          :if={@reading.server}
          id="license-enterprise"
          class="max-w-3xl space-y-4 rounded-lg border border-accent-border bg-surface-1 p-4 text-sm"
        >
          <div class="flex flex-wrap items-center gap-3">
            <.icon name="hero-sparkles" class="size-5 text-accent-ink" />
            <h2 class="text-base font-semibold">Enterprise</h2>
            <.badge :if={next_step?(@reading)} id="enterprise-next-step" kind={:accent}>
              Next step
            </.badge>
            <.badge
              :if={@reading.enterprise_request}
              id="enterprise-state"
              kind={badge_kind(@reading.enterprise_request.state)}
            >
              {request_state(@reading.enterprise_request.state)}
            </.badge>
          </div>

          <ol
            :if={@reading.enterprise_request}
            id="enterprise-timeline"
            class="space-y-3"
          >
            <li
              :for={step <- timeline(@reading.enterprise_request, @reading.enterprise_request_sent)}
              id={"enterprise-step-#{step.id}"}
              class="grid grid-cols-[1.5rem_1fr_auto] gap-3"
            >
              <.icon
                name={step_icon(step.done)}
                class={step_class(step.done)}
              />
              <div>
                <p class="font-medium">{step.title}</p>
                <p class="text-fg-secondary">{step.text}</p>
              </div>
              <span class="font-mono text-xs text-fg-tertiary">{step.time}</span>
            </li>
          </ol>

          <p
            :if={sent_refused?(@reading.enterprise_request_sent)}
            id="enterprise-sent-result"
            class="text-error-ink"
          >
            EHOS sent the last request at {time(@reading.enterprise_request_sent.sent_at)} UTC. {result(
              @reading.enterprise_request_sent.result
            )}
          </p>

          <%= cond do %>
            <%!-- Before an open request: no report would ever move its state. --%>
            <% @reading.in_force && @reading.in_force.report == :none -> %>
              <p id="enterprise-no-report">
                The license in force allows no report, so a decision and a license cannot reach
                this installation from the license server. Install an Enterprise license from its
                file instead.
              </p>
            <% not may_ask?(@reading.enterprise_request) -> %>
              <p id="enterprise-open">
                This installation has an open request. It can ask again when the request has an
                Enterprise license or is closed.
              </p>
            <% is_nil(@reading.in_force) -> %>
              <p id="enterprise-unregistered">
                Register the installation before you ask for Enterprise.
              </p>
            <% true -> %>
              <.form
                for={@enterprise_form}
                id="enterprise-form"
                phx-change="enterprise_change"
                phx-submit="request_enterprise"
                class="space-y-3"
              >
                <p>
                  Ask EmpoweredHouse for an Enterprise license. This installation signs the request
                  with its key, so EmpoweredHouse knows which installation asks. EmpoweredHouse
                  promises a decision within 2 days.
                </p>
                <p :if={enterprise_held?(@reading.in_force)} id="enterprise-next-period">
                  This installation holds an Enterprise license in force, so the request asks for
                  the next period. EmpoweredHouse issues the new license to start when the
                  Enterprise licenses that the installation holds end.
                </p>
                <.input
                  field={@enterprise_form[:legal_name]}
                  type="text"
                  label="Legal name"
                  placeholder="Example Company Ltd"
                  maxlength="200"
                  autocomplete="organization"
                />
                <p class="text-xs text-fg-tertiary">
                  The name of the company as the register of companies writes it. EmpoweredHouse
                  checks it, and the Enterprise license names it.
                </p>
                <.input
                  field={@enterprise_form[:country]}
                  type="text"
                  label="Country"
                  placeholder="PL"
                  maxlength="2"
                  autocomplete="country"
                />
                <p class="text-xs text-fg-tertiary">
                  The country where the company is registered, as a code of 2 letters.
                </p>
                <.input
                  field={@enterprise_form[:contact]}
                  type="email"
                  label="Contact email"
                  placeholder="it@example.com"
                  maxlength="254"
                  autocomplete="email"
                />
                <p class="text-xs text-fg-tertiary">
                  The person EmpoweredHouse writes to about the terms. If empty, EmpoweredHouse
                  writes to the email of the registration.
                </p>
                <.button id="request-enterprise" variant="primary">Ask for Enterprise</.button>
              </.form>
          <% end %>
        </section>

        <.disclosure id="license-advanced" title="Advanced: the report and the registration">
          <div id="license-report-state" class="space-y-3 text-sm">
            <div :if={@reading.server && @reading.in_force} class="space-y-2">
              <p>
                EHOS sends the report on its own. Check now sends it at once, and keeps the
                licenses that the answer brings. Register again only if the license server no
                longer knows this installation.
              </p>
              <div class="flex flex-wrap gap-2">
                <.button id="check-license" phx-click="refresh">Check now</.button>
                <.button id="register-again" phx-click="register">Register again</.button>
              </div>
            </div>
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
        </.disclosure>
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
         |> assign(
           reading: reading,
           reread: nil,
           registered_again: false,
           enterprise_form: enterprise_form(%{}, [])
         )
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
         |> assign(:registered_again, socket.assigns.reading.in_force != nil)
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

  def handle_event("enterprise_change", params, socket) do
    {:noreply, assign(socket, :enterprise_form, enterprise_form(params["enterprise"], []))}
  end

  def handle_event("request_enterprise", params, socket) do
    asked = params["enterprise"]

    case Licensing.request_enterprise(socket.assigns.current_scope, asked) do
      {:ok, request} ->
        {:noreply,
         socket
         |> reread()
         |> assign(:enterprise_form, enterprise_form(%{}, []))
         |> put_flash(
           :info,
           "EHOS sent the Enterprise request. EmpoweredHouse promises a decision by " <>
             "#{time(request.decide_by)} UTC."
         )}

      {:error, reason} when reason in @enterprise_refusals ->
        {:noreply,
         assign(
           socket,
           :enterprise_form,
           enterprise_form(asked, [{field(reason), refusal(reason)}])
         )}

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

  defp enterprise_form(params, errors),
    do: Forms.form(@enterprise_fields, params, as: :enterprise, errors: errors)

  defp field(:invalid_legal_name), do: :legal_name
  defp field(:invalid_country), do: :country
  defp field(:invalid_contact), do: :contact

  # With a license in force, a registration shows while its code waits, and how it ended only
  # after Register again on this page: one that ended before the license came needs nothing more.
  defp registration_shown?(%{registration: nil}, _registered_again), do: false
  defp registration_shown?(%{in_force: nil}, _registered_again), do: true
  defp registration_shown?(%{registration: %{state: :pending}}, _registered_again), do: true
  defp registration_shown?(%{registration: %{state: :registered}}, _registered_again), do: false
  defp registration_shown?(_reading, registered_again), do: registered_again

  defp registered(%{state: :registered}),
    do: "The installation is registered. Each report brings the licenses that it holds."

  defp registered(_registration), do: "The installation holds a license in force."

  # Enterprise is the next step under a Community license, until a request is open.
  defp next_step?(%{in_force: %{edition: :ce, report: report}, enterprise_request: request}),
    do: report != :none and may_ask?(request)

  defp next_step?(_reading), do: false

  # D-251: an installation has at most one open request.
  defp may_ask?(nil), do: true
  defp may_ask?(%{state: state}), do: state in [:licensed, :closed]

  # D-251, amended on 19 December 2026: while an EE license is in force, a request asks for the
  # next period.
  defp enterprise_held?(%{edition: :ee}), do: true
  defp enterprise_held?(_in_force), do: false

  defp sent_refused?(%{result: result}), do: result not in ["ok", "request_open"]
  defp sent_refused?(nil), do: false

  defp request_state(:waiting), do: "Waiting for a decision"
  defp request_state(:accepted), do: "Accepted"
  defp request_state(:licensed), do: "Licensed"
  defp request_state(:closed), do: "Closed"

  defp badge_kind(:closed), do: :error
  defp badge_kind(:licensed), do: :accent
  defp badge_kind(_open), do: :neutral

  defp step_icon(true), do: "hero-check-circle"
  defp step_icon(false), do: "hero-clock"

  defp step_class(true), do: "mt-0.5 size-5 text-accent-ink"
  defp step_class(false), do: "mt-0.5 size-5 text-fg-tertiary"

  # The request's way: asked, decided, terms agreed, licensed; or closed after it was asked.
  defp timeline(request, sent) do
    [asked_step(request, sent) | later_steps(request)]
  end

  defp asked_step(request, sent) do
    %{
      id: "asked",
      done: true,
      title: "Asked",
      text: asked_text(request.id, sent),
      time: "#{time(request.asked_at)} UTC"
    }
  end

  # The last ask names the request shown only when the server made that request of it: a refused
  # or failed ask leaves the state of an earlier one, and a report can bring a request whose ask
  # EHOS never recorded.
  defp asked_text(id, %{request_id: id, legal_name: name, country: country, contact: contact})
       when is_binary(id) do
    "This installation asked for Enterprise for #{name}, #{country}. " <>
      if(contact,
        do: "EmpoweredHouse writes to #{contact}.",
        else: "EmpoweredHouse writes to the email of the registration."
      )
  end

  defp asked_text(_id, _other), do: "This installation asked for Enterprise."

  defp later_steps(%{state: :closed} = request) do
    [
      %{
        id: "closed",
        done: true,
        title: "Closed",
        text:
          "EmpoweredHouse closed the request with no license: #{request.reason} " <>
            "You can ask again.",
        time: ""
      }
    ]
  end

  defp later_steps(request) do
    decided = request.state != :waiting
    agreed = request.license_by != nil
    licensed = request.state == :licensed

    [
      %{
        id: "decided",
        done: decided,
        title: if(decided, do: "Accepted", else: "Decision"),
        text:
          if(decided,
            do: "EmpoweredHouse accepted the request, and writes to the contact about the terms.",
            else:
              "EmpoweredHouse checks the legal name and the country, and accepts or closes the request."
          ),
        time: "by #{time(request.decide_by)} UTC"
      },
      %{
        id: "agreed",
        done: agreed,
        title: "Terms agreed",
        text:
          if(agreed,
            do: "The company and EmpoweredHouse agreed the terms.",
            else: "The company and EmpoweredHouse agree the terms, such as a signed agreement."
          ),
        time: ""
      },
      %{
        id: "licensed",
        done: licensed,
        title: "Licensed",
        text:
          if(licensed,
            do:
              "EmpoweredHouse signed the Enterprise license #{request.license}. A report brings it.",
            else: "A founder of EmpoweredHouse signs the Enterprise license. A report brings it."
          ),
        time: if(agreed, do: "by #{time(request.license_by)} UTC", else: "")
      }
    ]
  end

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
  @spec refusal(Licensing.refusal() | Licensing.request_refusal() | :invalid_report) ::
          String.t()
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
      "The license in force allows no report, so EHOS sends nothing to the license server. " <>
        "Install a new license from its file to change it."

  def refusal(:upgrade),
    do: "An upgrade of EHOS is in progress. Try again when the upgrade is done."

  def refusal(:invalid_legal_name),
    do: "Write the legal name of the company, from 1 to 200 bytes, with no control characters."

  def refusal(:invalid_country),
    do: "Write the country as its code of 2 letters, such as PL."

  def refusal(:invalid_contact),
    do: "Write one email address of at most 254 ASCII characters, or leave the field empty."

  def refusal(:request_open),
    do:
      "This installation has an open Enterprise request, so the license server refused another. " <>
        "The License page shows the open request."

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
    do: "The license server refused the call, because it is addressed to another server."

  defp call_error({:refused, "stale_request"}),
    do: "The license server refused the request, because the clock of the installation is wrong."

  defp call_error({:refused, "replayed_request"}),
    do: "The license server refused the request, because it received the request before."

  defp call_error({:refused, "invalid_request"}),
    do:
      "The license server refused the request, because a field is not in its bounds. " <>
        "Correct the field, then ask again."

  defp call_error({:refused, "stale_report"}),
    do: "The license server refused the report, because the clock of the installation is wrong."

  defp call_error({:refused, "invalid_signature"}),
    do: "The license server refused the signature of the installation."

  defp call_error({:refused, "unknown_installation"}),
    do: "The license server does not know this installation. Register the installation again."

  defp call_error({:refused, "replayed_report"}),
    do: "The license server refused the report, because it received the report before."

  defp call_error({:refused, "no_community_license"}),
    do:
      "The license server refused the request, because it holds no Community license in force " <>
        "for this installation. To get the licenses that it holds, select Check now under " <>
        "Advanced, or run ehosctl license refresh."

  defp call_error({:refused, code}), do: "The license server refused the call (#{code})."

  defp held, do: "The licenses that the installation holds stay in force."
end
