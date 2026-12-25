defmodule EhosWeb.LicenseLive do
  @moduledoc """
  The installation's tab License, at `/installation/license` (D-212): the installation's
  identifier, its state, the license in force with its features and dates, then every license it
  holds, with a form that installs a license from a file; the license server: "Register", while
  no license is in force, and that the installation is registered once one is. While a
  registration waits, the page says so, with the code, a button that opens the license server,
  "Check now", and a new code only after a warning that EHOS stops asking about the one shown.
  Enterprise (D-251), set apart as the next step under a Community license: the state of the
  installation's request as a timeline, with no deadlines (D-254), and, while no request is open,
  "Ask for Enterprise", which opens the license server's page in a new tab with a token the
  installation signs; back on the console's tab, the page sends a report once, and while a
  request is open it offers "Check now" and reads again every 30 seconds. Last, closed under "Advanced", what a person seldom needs: "Check now" and
  "Register again", each with what it does; the facts of the report as a list: whether the full
  report or its minimum is sent, which only `ehosctl license report` changes, the last report and
  how it ended; then the content of the last report as JSON, and the signed report to copy.

  It needs `ehos.license.manage` at the platform, which only `ehos.administrator` holds. `GET` and
  `POST /api/v1/license`, and the `register`, `refresh` and `enterprise-page` routes under it, do
  the same, from the same functions (`Ehos.Licensing`), which check and record each decision. The
  `report` route under it, as `ehosctl license report`, changes what the page only shows.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, "ehos.license.manage"

  import EhosWeb.CopyComponents, only: [copy_button: 1]
  import EhosWeb.InstallationComponents
  import EhosWeb.JSONComponents, only: [json_block: 1]

  on_mount {EhosWeb.ObjectHooks, :installation}

  alias Ehos.Licensing
  alias EhosWeb.EnterpriseWarning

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
          <%!-- #2751: when Enterprise ends, counting the Enterprise licenses that follow it, and
          from when it may be renewed. --%>
          <%= if @reading.enterprise do %>
            <%!-- Only when an Enterprise license that follows the one in force moves the end. --%>
            <%= if chained?(@reading) do %>
              <dt class="text-fg-tertiary">Enterprise until, UTC</dt>
              <dd id="license-enterprise-until">{time(@reading.enterprise.ends_at)}</dd>
            <% end %>
            <%!-- D-247: the end of the Enterprise license in force, with the days left. --%>
            <%= if !@reading.enterprise.ended do %>
              <dt class="text-fg-tertiary">Enterprise ends, UTC</dt>
              <dd id="license-enterprise-ends">
                {day(@reading.enterprise.ends_at)}, in {days(@reading.enterprise.days_left)}
              </dd>
            <% end %>
            <dt class="text-fg-tertiary">Renewal</dt>
            <dd id="license-renewal">{renewal(@reading.enterprise)}</dd>
          <% end %>
          <dt class="text-fg-tertiary">Enterprise features</dt>
          <dd id="license-known-features">{known_features(@reading.features)}</dd>
        </dl>

        <%!-- D-247: the warning while it holds, in the banner's words, and each lapse it is not
        about; the Renewal row says what to do. --%>
        <.notice
          :if={@reading.warning}
          id="license-warning"
          kind={if(@reading.warning.closable, do: :info, else: :error)}
          class="max-w-3xl"
        >
          {EnterpriseWarning.why(@reading.warning)}
        </.notice>
        <ul
          :if={other_lapses(@reading) != []}
          id="license-lapses"
          class="max-w-3xl space-y-1 text-sm"
        >
          <li
            :for={lapse <- other_lapses(@reading)}
            id={"license-lapse-#{Date.to_iso8601(lapse.date)}"}
          >
            {EnterpriseWarning.why(lapse)}
          </li>
        </ul>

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
            <section id="install-license-form-section" class="hidden max-w-xl space-y-4">
              <p class="text-sm">
                Choose the license file that EmpoweredHouse gave you. EHOS checks it before it
                keeps it. A newer license takes over from an older one when its period starts.
              </p>
              <.form
                for={%{}}
                id="install-license-form"
                class="space-y-4"
                phx-change="validate"
                phx-submit="install"
              >
                <div class="fieldset">
                  <label for={@uploads.license.ref} class="label mb-1">License file</label>
                  <.live_file_input upload={@uploads.license} class="file-input w-full" />
                  <%= for entry <- @uploads.license.entries, error <- upload_errors(@uploads.license, entry) do %>
                    <p id="license-upload-error" class="mt-1 text-[13px] text-error-ink">
                      {upload_error(error)}
                    </p>
                  <% end %>
                </div>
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
              :if={!@reading.in_force and !waits?(@reading)}
              id="register-license"
              variant="primary"
              phx-click="register"
            >
              Register the installation
            </.button>
            <p
              :if={!@reading.in_force and !waits?(@reading)}
              id="license-ehosctl"
              class="text-fg-secondary"
            >
              You can also register from a terminal:
              <code class="font-mono">ehosctl license register</code>
              shows a code in the same way, and waits until the registration ends.
            </p>
          <% else %>
            <p id="license-server-off">
              This installation makes no call to a license server. Install each license from its
              file.
            </p>
          <% end %>

          <div
            :if={registration_shown?(@reading, @registered_again)}
            id="license-registration"
            phx-hook=".ShowRegistration"
          >
            <%= case @reading.registration.state do %>
              <% :pending -> %>
                <div
                  id="license-waiting"
                  class="space-y-4 rounded-lg border border-line-faint bg-surface-1 p-4"
                >
                  <div class="flex items-center gap-2">
                    <.icon
                      name="hero-arrow-path"
                      class="size-5 text-fg-tertiary motion-safe:animate-spin"
                    />
                    <h3 class="font-semibold">Waiting for the license server</h3>
                  </div>
                  <ol class="list-decimal space-y-1 pl-5">
                    <li>Open the license server, and enter the code there.</li>
                    <li>Compare the installation identifier on that page with this one.</li>
                    <li>Confirm the link that the license server sends to your mail.</li>
                  </ol>
                  <dl class="grid grid-cols-[10rem_1fr] gap-x-4 gap-y-2">
                    <dt class="text-fg-tertiary">Code</dt>
                    <dd class="flex items-center gap-2">
                      <strong id="license-user-code" class="font-mono text-lg tracking-wider">
                        {@reading.registration.user_code}
                      </strong>
                      <.copy_button
                        id="copy-license-user-code"
                        value={@reading.registration.user_code}
                        label="the code"
                      />
                    </dd>
                    <dt class="text-fg-tertiary">Installation identifier</dt>
                    <dd id="license-registration-identifier" class="font-mono break-all">
                      {@reading.identifier}
                    </dd>
                    <dt class="text-fg-tertiary">The code ends</dt>
                    <dd id="license-registration-ends">
                      {time(@reading.registration.expires_at)} UTC
                    </dd>
                  </dl>
                  <div class="flex flex-wrap items-center gap-2">
                    <.button
                      id="license-verification"
                      variant="primary"
                      href={
                        @reading.registration.verification_uri_complete ||
                          @reading.registration.verification_uri
                      }
                      target="_blank"
                      rel="noopener"
                    >
                      Open the license server
                      <.icon name="hero-arrow-top-right-on-square" class="size-4" />
                    </.button>
                    <.button id="check-registration" phx-click="refresh">Check now</.button>
                    <.button
                      id="restart-registration"
                      phx-click="register"
                      data-confirm={restart(@reading.registration)}
                    >
                      Start again with a new code
                    </.button>
                  </div>
                  <p class="text-fg-secondary">
                    EHOS asks the license server for the license at the interval that the license
                    server sets. This page shows the answer by itself. If that interval has passed,
                    Check now asks at once.
                  </p>
                  <p id="license-ehosctl-waiting" class="text-fg-secondary">
                    In a terminal, <code class="font-mono">ehosctl license register</code>
                    starts a new code. EHOS then stops asking about the code above.
                  </p>
                </div>
              <% state -> %>
                <p id="license-registration-ended">{registration(state)}</p>
            <% end %>
            <script :type={Phoenix.LiveView.ColocatedHook} name=".ShowRegistration">
              // #2749: Register again is far below, under Advanced, so the code it brings is
              // brought into view where the person can read it. The server asks for it after
              // each Register again, also when the code replaces one already shown; on no
              // other render.
              export default {
                mounted() {
                  this.handleEvent("license:show-registration", () => {
                    this.el.scrollIntoView({block: "nearest", behavior: "smooth"})
                  })
                }
              }
            </script>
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
            <.badge :if={enterprise_in_force?(@reading)} id="enterprise-in-force-badge" kind={:accent}>
              In force
            </.badge>
            <.badge
              :if={timeline?(@reading.enterprise_request)}
              id="enterprise-state"
              kind={badge_kind(@reading.enterprise_request.state)}
            >
              {request_state(@reading.enterprise_request.state)}
            </.badge>
          </div>

          <%!-- #2751: the request's way shows while it is open, or closed; once licensed, the
          panel says what is in force instead. --%>
          <ol
            :if={timeline?(@reading.enterprise_request)}
            id="enterprise-timeline"
            class="space-y-3"
          >
            <li
              :for={step <- timeline(@reading.enterprise_request)}
              id={"enterprise-step-#{step.id}"}
              class="grid grid-cols-[1.5rem_1fr] gap-3"
            >
              <.icon
                name={step_icon(step.done)}
                class={step_class(step.done)}
              />
              <div>
                <p class="font-medium">{step.title}</p>
                <p class="text-fg-secondary">{step.text}</p>
              </div>
            </li>
          </ol>

          <%= cond do %>
            <%!-- Before an open request: no report would ever move its state. --%>
            <% @reading.in_force && @reading.in_force.report == :none -> %>
              <p id="enterprise-no-report">
                The license in force allows no report, so a decision and a license cannot reach
                this installation from the license server. Install an Enterprise license from its
                file instead.
              </p>
            <% not may_ask?(@reading.enterprise_request) -> %>
              <div id="enterprise-open" class="space-y-3">
                <p>
                  This installation has an open request. It can ask again when the request has an
                  Enterprise license or is closed.
                </p>
                <.enterprise_check report={@reading.report} />
              </div>
            <% is_nil(@reading.in_force) -> %>
              <p id="enterprise-unregistered">
                Register the installation before you ask for Enterprise.
              </p>
            <% enterprise_in_force?(@reading) -> %>
              <div id="enterprise-in-force" class="space-y-3">
                <p id="enterprise-until">
                  Enterprise is in force until {day(@reading.enterprise.ends_at)}, UTC. {enterprise_features(
                    @reading.in_force.features
                  )}
                </p>
                <%= if @reading.enterprise.renewal_open do %>
                  <div id="enterprise-renew" class="space-y-3">
                    <p id="enterprise-next-period">
                      Ask EmpoweredHouse for the next period before the license ends. The new
                      license starts when the Enterprise licenses that the installation holds end.
                      The button opens a page of the license server in a new tab.
                    </p>
                    <.enterprise_check :if={@asking} report={@reading.report} />
                    <.button
                      id="renew-enterprise"
                      type="button"
                      phx-hook=".EnterprisePage"
                    >
                      Renew Enterprise
                    </.button>
                  </div>
                <% else %>
                  <p id="enterprise-renewal-later" class="text-fg-secondary">
                    You can renew Enterprise from {day(@reading.enterprise.renewal_from)}, {renewal_days()} days before it ends.
                  </p>
                <% end %>
              </div>
            <% true -> %>
              <div id="enterprise-ask" class="space-y-3">
                <p :if={lapsed?(@reading)} id="enterprise-lapsed">
                  The Enterprise license ended on {day(@reading.enterprise.ends_at)}, UTC. Its
                  features add nothing new, and what they set up still holds. Ask for a new
                  Enterprise license to turn them on again.
                </p>
                <p>
                  Ask EmpoweredHouse for an Enterprise license. The button opens a page of the
                  license server in a new tab. On that page, check the name of the company, and
                  give the country, the address and the tax number for the invoice.
                </p>
                <p class="text-xs text-fg-tertiary">
                  This installation signs the address of the page with its key, so the license
                  server knows which installation asks. The address works once, within 10
                  minutes. If the page opens nothing for a new address, the license server may
                  not know this installation: register it again under Advanced.
                </p>
                <.enterprise_check :if={@asking} report={@reading.report} />
                <.button
                  id="request-enterprise"
                  type="button"
                  variant="primary"
                  phx-hook=".EnterprisePage"
                >
                  Ask for Enterprise
                </.button>
              </div>
          <% end %>
          <script :type={Phoenix.LiveView.ColocatedHook} name=".EnterprisePage">
            // D-251, amended on 20 December 2026 (#2710): the click opens an empty tab at
            // once, while the browser still counts it as the person's own act, so no
            // pop-up blocker stops it. EHOS then signs the page's address, and the tab goes
            // there with no way back to the console. If EHOS refuses, the tab closes and the
            // console says why. If the browser blocks the tab, EHOS signs nothing and the
            // console says what to do; the console itself stays. A form cannot do it: the
            // console's `form-action 'self'` refuses a redirect to the license server.
            // #2750: when the person comes back to the console's tab, EHOS checks with the
            // license server once, so the request just sent shows at once.
            export default {
              mounted() {
                this.opened = false
                this.returned = () => {
                  if (this.opened && document.visibilityState === "visible") {
                    this.opened = false
                    this.pushEvent("enterprise_page_returned", {})
                  }
                }
                document.addEventListener("visibilitychange", this.returned)
                this.el.addEventListener("click", () => {
                  const tab = window.open("", "_blank")
                  if (!tab) {
                    this.pushEvent("enterprise_tab_blocked", {})
                    return
                  }
                  this.pushEvent("open_enterprise_page", {}, (reply) => {
                    if (reply.url) {
                      tab.opener = null
                      tab.location.replace(reply.url)
                      this.opened = true
                    } else {
                      tab.close()
                    }
                  })
                })
              },
              destroyed() {
                document.removeEventListener("visibilitychange", this.returned)
              }
            }
          </script>
        </section>

        <.disclosure id="license-advanced" title="Advanced: the report and the registration">
          <div id="license-report-state" class="space-y-6 text-sm">
            <div :if={@reading.server && @reading.in_force} id="license-actions" class="space-y-3">
              <div class="grid gap-x-4 gap-y-1 sm:grid-cols-[9rem_1fr] sm:items-start">
                <.button
                  id="check-license"
                  class="btn btn-secondary justify-self-start"
                  phx-click="refresh"
                >
                  Check now
                </.button>
                <p id="check-license-explained" class="text-fg-secondary sm:pt-1.5">
                  Send the report now, and get the answer: new licenses, revoked ones and the state
                  of an Enterprise request. Use it after EmpoweredHouse issues or revokes a license.
                </p>
              </div>
              <div class="grid gap-x-4 gap-y-1 sm:grid-cols-[9rem_1fr] sm:items-start">
                <.button
                  id="register-again"
                  class="btn btn-secondary justify-self-start"
                  phx-click="register"
                  data-confirm={register_again(@reading)}
                >
                  Register again
                </.button>
                <p id="register-again-explained" class="text-fg-secondary sm:pt-1.5">
                  Use it only in two cases: EmpoweredHouse asks for it on this page, or the license
                  server forgets this installation. EmpoweredHouse asks in the reason of a closed
                  Enterprise request. The license server forgets an installation when
                  EmpoweredHouse erases its data. The licenses that the installation holds stay in
                  force.
                </p>
              </div>
            </div>

            <div id="license-report-facts">
              <.list>
                <:item title="What EHOS sends">
                  <span id="license-report-extent">{extent(@reading.report.full)}</span>
                </:item>
                <:item title="The last report">
                  <span :if={@reading.report.last} id="license-report-last">
                    EHOS sent it at {time(@reading.report.last.sent_at)} UTC. {result(
                      @reading.report.last.result
                    )}
                  </span>
                  <span :if={!@reading.report.last} id="license-report-none">
                    EHOS has sent no report.
                  </span>
                </:item>
                <:item :if={@reading.report.next_at} title="The next report">
                  <span id="license-report-next">
                    It is due at {time(@reading.report.next_at)} UTC.
                  </span>
                </:item>
                <:item title="Change what EHOS sends">
                  <div id="license-report-change">
                    <p>
                      To send only the minimum, run <code class="font-mono">ehosctl license report off</code>.
                    </p>
                    <p>
                      To send the full report, run <code class="font-mono">ehosctl license report on</code>.
                    </p>
                  </div>
                </:item>
              </.list>
            </div>

            <div :if={@reading.report.last} id="license-report-content" class="space-y-3">
              <h3 class="font-medium">The content of the last report</h3>
              <%= case claims(@reading.report.last.body) do %>
                <% nil -> %>
                  <p id="license-report-unreadable">
                    EHOS cannot read the content of this report. The copy button holds the report as EHOS sent it.
                  </p>
                <% claims -> %>
                  <.json_block id="license-report-claims" value={claims} />
              <% end %>
              <div class="flex flex-wrap items-center gap-3">
                <.copy_button
                  id="copy-license-report"
                  value={@reading.report.last.body}
                  label="the signed report"
                >
                  Copy the signed report
                </.copy_button>
                <p class="text-fg-secondary">
                  The installation signs each report with its key. Copy the signed report to check
                  its signature.
                </p>
              </div>
            </div>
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
           asking: false,
           asked: nil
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
    seen = seen(socket.assigns.reading)

    case Licensing.register(socket.assigns.current_scope, replaces: seen) do
      {:ok, registration} ->
        {:noreply,
         socket
         |> reread()
         |> then(&assign(&1, :registered_again, &1.assigns.reading.in_force != nil))
         |> shows_registration()
         |> rereads()
         |> put_flash(
           :info,
           "The license server gave the code #{registration.user_code}. Select Open the " <>
             "license server. Enter the code there."
         )}

      {:error, :replaced} ->
        {:noreply, socket |> reread() |> rereads() |> put_flash(:error, refusal(:replaced))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, refusal(reason))}
    end
  end

  def handle_event("refresh", _params, socket) do
    case Licensing.refresh(socket.assigns.current_scope) do
      {:ok, reading, refreshed} ->
        {:noreply,
         socket
         |> assign(:reading, reading)
         |> rereads()
         |> put_flash(:info, refreshed(refreshed, reading))}

      {:error, reason} ->
        {:noreply, socket |> reread() |> put_flash(:error, refusal(reason))}
    end
  end

  # D-251: the address of the license server's page, for the tab the button opened. A refusal
  # answers no address, so the tab closes, and the page says why.
  def handle_event("open_enterprise_page", _params, socket) do
    case Licensing.enterprise_page(socket.assigns.current_scope) do
      {:ok, page} ->
        {:reply, %{url: page.url},
         socket
         |> asking()
         |> rereads()
         |> put_flash(
           :info,
           "EHOS opened the page of the license server. After you send the request there, " <>
             "the request shows here."
         )}

      {:error, reason} ->
        {:reply, %{}, socket |> reread() |> put_flash(:error, refusal(reason))}
    end
  end

  # #2750: the person came back from the license server's page. A request sent there shows at
  # once; a failed check says so, as Check now does.
  def handle_event("enterprise_page_returned", _params, %{assigns: %{asking: false}} = socket),
    do: {:noreply, socket}

  def handle_event("enterprise_page_returned", _params, socket) do
    case Licensing.refresh(socket.assigns.current_scope) do
      {:ok, reading, _refreshed} -> {:noreply, socket |> assign(:reading, reading) |> rereads()}
      {:error, reason} -> {:noreply, socket |> reread() |> put_flash(:error, refusal(reason))}
    end
  end

  # The browser blocked the tab the button opens, so EHOS signed nothing.
  def handle_event("enterprise_tab_blocked", _params, socket) do
    {:noreply,
     put_flash(
       socket,
       :error,
       "Your browser blocked the new tab, so EHOS did not open the page of the license server. " <>
         "Allow pop-ups for this console, then select Ask for Enterprise again."
     )}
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
  # may come through any node. While an Enterprise request is open, or after the page to ask for
  # one opened here, it reads again every 30 seconds, so a report any node sends shows. One
  # reread is scheduled at a time, however often a person clicks.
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

  def handle_info({:asked, timer}, %{assigns: %{asked: timer}} = socket),
    do: {:noreply, assign(socket, asking: false, asked: nil)}

  def handle_info({:asked, _earlier}, socket), do: {:noreply, socket}

  # The installation reports more often for the hour after the page opens; so long, the panel
  # waits for the request a person sends there.
  # Each Ask starts its own hour: a timer from an earlier one ends nothing.
  defp asking(socket) do
    timer = make_ref()
    _ref = Process.send_after(self(), {:asked, timer}, :timer.hours(1))
    assign(socket, asking: true, asked: timer)
  end

  defp rereads(%{assigns: %{reread: nil}} = socket) do
    case reread_ms(socket.assigns) do
      ms when is_integer(ms) and ms > 0 ->
        if connected?(socket),
          do: assign(socket, :reread, Process.send_after(self(), :reread, ms)),
          else: socket

      nil ->
        socket
    end
  end

  defp rereads(socket), do: socket

  defp reread_ms(%{reading: %{registration: %{state: :pending}}}), do: 5_000

  defp reread_ms(%{reading: %{enterprise_request: %{state: state}}})
       when state in [:waiting, :accepted], do: 30_000

  defp reread_ms(%{asking: true}), do: 30_000
  defp reread_ms(_assigns), do: nil

  # #2750: while a request is open, the panel says when EHOS last checked, and checks now.
  attr :report, :map, required: true

  defp enterprise_check(assigns) do
    ~H"""
    <div id="enterprise-check" class="flex flex-wrap items-center gap-3">
      <.button id="enterprise-check-now" phx-click="refresh">Check now</.button>
      <span id="enterprise-checked" class="text-fg-secondary">
        {checked(@report.last)} While a request is open, EHOS checks every 15 minutes for 2 days, then every hour.
      </span>
    </div>
    """
  end

  defp checked(nil), do: "EHOS has not checked yet."
  defp checked(%{result: "ok"} = last), do: "EHOS checked at #{time(last.sent_at)} UTC."
  defp checked(last), do: "EHOS could not check at #{time(last.sent_at)} UTC."

  # With a license in force, a registration shows while its code waits, and how it ended only
  # after Register again on this page: one that ended before the license came needs nothing more.
  defp registration_shown?(%{registration: nil}, _registered_again), do: false
  defp registration_shown?(%{in_force: nil}, _registered_again), do: true
  defp registration_shown?(%{registration: %{state: :pending}}, _registered_again), do: true
  defp registration_shown?(%{registration: %{state: :registered}}, _registered_again), do: false
  defp registration_shown?(_reading, registered_again), do: registered_again

  defp waits?(%{registration: %{state: :pending}}), do: true
  defp waits?(_reading), do: false

  # The code that the page shows waiting, which a new code may replace; `nil` when none waits.
  defp seen(%{registration: %{state: :pending, user_code: code}}), do: code
  defp seen(_reading), do: nil

  # What Check now did: whether the report went, and how the registration that waited stands. Its
  # state is read after the check, as a code may end while the license server is asked.
  defp refreshed(refreshed, reading) do
    [
      refreshed.report == :answered && "EHOS sent the report, and the license server answered.",
      refreshed.registration && registration_now(reading.registration)
    ]
    |> Enum.filter(& &1)
    |> said()
  end

  defp registration_now(%{state: :pending, user_code: code}),
    do:
      "The license server has not sent the license for the code #{code} yet. EHOS asks it " <>
        "again at the interval that it sets."

  defp registration_now(%{state: state}), do: registration(state)

  defp said([]), do: "The license server sent nothing new."
  defp said(sentences), do: Enum.join(sentences, " ")

  defp restart(registration),
    do:
      "Start again with a new code? EHOS stops asking about the code " <>
        "#{registration.user_code}, so the installation does not register with it. If you " <>
        "entered it on the license server already, select Cancel."

  defp register_again(reading) do
    if waits?(reading),
      do: restart(reading.registration),
      else:
        "Register the installation again? Do this in two cases only. EmpoweredHouse asks for " <>
          "it in the reason of a closed Enterprise request on this page. Or the license " <>
          "server forgets this installation, after EmpoweredHouse erases its data. The " <>
          "licenses that the installation holds stay in force."
  end

  # Register again sits under Advanced, far from the code it brings.
  defp shows_registration(%{assigns: %{registered_again: true}} = socket),
    do: push_event(socket, "license:show-registration", %{})

  defp shows_registration(socket), do: socket

  defp registered(%{state: :registered}),
    do: "The installation is registered. Each report brings the licenses that it holds."

  defp registered(_registration), do: "The installation holds a license in force."

  # Enterprise is the next step under a Community license that has no request: a request shows
  # its own state instead, so the panel has one badge.
  defp next_step?(%{in_force: %{edition: :ce, report: report}, enterprise_request: nil}),
    do: report != :none

  defp next_step?(_reading), do: false

  # D-251: an installation has at most one open request.
  defp may_ask?(nil), do: true
  defp may_ask?(%{state: state}), do: state in [:licensed, :closed]

  # D-251, amended on 19 December 2026: while an EE license is in force, a request asks for the
  # next period; #2751: from 60 days before its end.
  defp enterprise_in_force?(%{enterprise: %{ended: false}}), do: true
  defp enterprise_in_force?(_reading), do: false

  defp lapsed?(%{state: :ee_lapsed, enterprise: %{ended: true}}), do: true
  defp lapsed?(_reading), do: false

  # Once licensed, the panel says what is in force, not the request's way.
  defp timeline?(%{state: state}), do: state in [:waiting, :accepted, :closed]
  defp timeline?(nil), do: false

  defp renewal_days, do: Licensing.renewal_days()

  defp chained?(%{enterprise: %{ended: false, ends_at: ends}, in_force: %{expires_at: expires}}),
    do: DateTime.compare(ends, expires) != :eq

  defp chained?(_reading), do: false

  defp enterprise_features([]), do: "The license names no Enterprise feature."
  defp enterprise_features(names), do: "The license turns on these features: #{features(names)}."

  # Without a license server, or under a license that allows no report, the panel asks for
  # nothing: the next license comes as a file.
  defp renewal(%{ended: true, online: true}),
    do: "Enterprise has ended. Ask for a new Enterprise license."

  defp renewal(%{ended: true}),
    do: "Enterprise has ended. Install a new Enterprise license from a file."

  defp renewal(%{online: false}),
    do: "Install the next Enterprise license from a file before Enterprise ends."

  defp renewal(%{renewal_open: true}), do: "You can renew Enterprise now."
  defp renewal(enterprise), do: "Opens on #{day(enterprise.renewal_from)}."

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
  defp timeline(request) do
    [asked_step(request) | later_steps(request)]
  end

  defp asked_step(request) do
    %{
      id: "asked",
      done: true,
      title: "Asked",
      text: "This installation asked for Enterprise on #{day(request.asked_at)}, UTC."
    }
  end

  defp later_steps(%{state: :closed} = request) do
    [
      %{
        id: "closed",
        done: true,
        title: "Closed",
        text:
          "EmpoweredHouse closed the request with no license: #{request.reason} " <>
            "You can ask again."
      }
    ]
  end

  defp later_steps(request) do
    decided = request.state != :waiting
    agreed = request.terms_agreed
    licensed = request.state == :licensed

    [
      %{
        id: "decided",
        done: decided,
        title: if(decided, do: "Accepted", else: "Decision"),
        text:
          if(decided,
            do:
              "EmpoweredHouse accepted the request, and writes to the email of the registration about the terms.",
            else:
              "EmpoweredHouse checks the legal name and the country, and accepts or closes the request."
          )
      },
      %{
        id: "agreed",
        done: agreed,
        title: "Terms agreed",
        text:
          if(agreed,
            do: "The company and EmpoweredHouse agreed the terms.",
            else: "The company and EmpoweredHouse agree the terms, such as a signed agreement."
          )
      },
      %{
        id: "licensed",
        done: licensed,
        title: "Licensed",
        text:
          if(licensed,
            do:
              "EmpoweredHouse issued the Enterprise license #{request.license}. A report brings it.",
            else: "EmpoweredHouse issues the Enterprise license. A report brings it."
          )
      }
    ]
  end

  defp extent(true),
    do:
      "EHOS sends the full report: the license, the version of EHOS, the digest and the " <>
        "commit of the image that runs, the number of applications, utility services and " <>
        "environments, and the Enterprise features in use."

  defp extent(false),
    do:
      "EHOS sends only the minimum of the report: the license, the version of EHOS, and the " <>
        "digest and the commit of the image that runs."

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

  # The report's claims, as the license server reads them; the copy button holds what was sent.
  defp claims(body) do
    body |> JOSE.JWS.peek_payload() |> Jason.decode!()
  rescue
    _ -> nil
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
    do: "Community. The Enterprise license has ended, and its features add nothing new."

  defp edition(:ce), do: "Community"
  defp edition(:ee), do: "Enterprise"

  defp known_features([]), do: "None in this version of EHOS"

  defp known_features(features),
    do: Enum.map_join(features, ", ", &"#{&1.label} (#{if(&1.on, do: "on", else: "off")})")

  defp days(1), do: "1 day"
  defp days(count), do: "#{count} days"

  defp features([]), do: "None"
  defp features(features), do: Enum.join(features, ", ")

  # A request's steps carry no time of their own in the protocol, so only the day it was asked shows.
  defp day(time), do: Calendar.strftime(time, "%-d %B %Y")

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
  @spec refusal(Licensing.refusal() | Licensing.call_refusal() | :invalid_report) ::
          String.t()
  def refusal(:forbidden),
    do:
      "Reading and installing a license needs ehos.license.manage. Ask an administrator of EHOS " <>
        "for the role ehos.administrator."

  def refusal(:replaced),
    do:
      "Another person started a new code after this page showed the registration. EHOS kept " <>
        "that code, and the page now shows it. Start again only if nobody uses that code."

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

  def refusal(:online_report_none),
    do:
      "The key that signed the license may not sign a license with no reports. Ask " <>
        "EmpoweredHouse for a closed-network license."

  def refusal(:online_lifetime),
    do:
      "The license holds for more than 15 months, which its key may not sign. Ask " <>
        "EmpoweredHouse for a license of 15 months or less."

  def refusal(:online_not_from_report),
    do:
      "EHOS takes this Enterprise license only from the license server, with the answer to a " <>
        "report. Select Check now to send a report."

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

  # The lapses the warning is not about: after a lapse, the warning already says it.
  defp other_lapses(%{warning: %{state: :lapsed, date: date}, lapses: lapses}),
    do: Enum.reject(lapses, &(&1.date == date))

  defp other_lapses(%{lapses: lapses}), do: lapses
end
