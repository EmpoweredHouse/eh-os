defmodule EhosWeb.EiRecipientsLive do
  @moduledoc """
  The installation's tab Empowered Intelligence (D-EI), at `/installation/empowered-intelligence`:
  the recipients of the `ei` role with the ends of their keys, and what each application in force
  in production lets out to them, in the table that the review of a promotion has
  (`EhosWeb.EiExportComponents`).

  It needs `ehos.ei_recipient.manage` at the platform. EHOS's API does the same at
  `/api/v1/ei-recipients`, `/api/v1/ei-exports` and `/api/v1/ei-pseudonym-key`, through `Ehos.EiRecipients` and `Ehos.EiReads`,
  which check and record each decision. While the Enterprise license does not turn on
  `empowered_intelligence_export`, the page says why (D-247) and stops the button that adds a
  recipient. A key that ends no later, the removals and what applications let out stay, and a later
  end is refused with the same sentence.

  A key file is shown once, after it is made, and takes the focus. Only its struct is kept, whose
  `inspect/1` leaves the private half out, so a crash report does not carry it. It stays until Done,
  the file of another key, the removal of its key, or the end of the page's connection, as when a
  person leaves the page. While it is open, the page asks before it makes another.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, "ehos.ei_recipient.manage"

  import EhosWeb.CopyComponents
  import EhosWeb.EiExportComponents
  import EhosWeb.InstallationComponents
  import EhosWeb.LicenseComponents

  on_mount {EhosWeb.ObjectHooks, :installation}

  alias Ehos.EiReads
  alias Ehos.EiRecipients
  alias Ehos.EiRecipients.KeyFile
  alias Ehos.Licensing
  alias Ehos.Licensing.Features
  alias EhosWeb.EiPseudonymKeyController
  alias EhosWeb.EiRecipientController
  alias EhosWeb.EnterpriseRequired
  alias EhosWeb.Forms

  @types %{name: :string, days: :string}
  # A key's longest life, which the form offers.
  @days "365"
  # From so many days before the last end of a recipient's keys, its row warns.
  @warned_days 30

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.installation_frame object={@object} active="empowered-intelligence" />

      <.notice :if={not @enabled} id="ei-not-enabled" class="flex gap-3">
        <.icon name="hero-exclamation-triangle" class="size-5 shrink-0 text-fg-tertiary" />
        <div class="space-y-1">
          <p>
            This installation does not run the role <code>ei</code>. No recipient can read, and you
            cannot add a recipient or a key.
          </p>
          <p>
            To turn the role on, run <code>{turn_on()}</code>. If you install the chart without <code>ehosctl</code>, set its value
            <code>ei.enabled</code>
            to <code>true</code>. <.docs_link path={guide()}>The installation guide</.docs_link>
          </p>
        </div>
      </.notice>

      <.key_changed :if={@pseudonym_key.offered} key={@pseudonym_key} />
      <%!-- This element and the place of the card's form are always on the page. If one came or
           went, the list after it would leave the page and return, and a button in it would lose the
           focus. --%>
      <div id="ei-key-file" class={is_nil(@key_file) && "hidden"}>
        <.key_file :if={@key_file} file={@key_file} />
      </div>

      <.enterprise_off
        :let={stop}
        id="ei-export-off"
        feature={Features.empowered_intelligence_export()}
        manages={@manages}
      >
        <.table_card id="ei-recipients" title="Recipients" count={@recipient_count}>
          <:description>
            A recipient is a system outside the installation, such as Empowered Intelligence. With a
            key that EHOS makes, it reads what the applications in production let out.
            <.docs_link path="architecture/authority/recipients.md">What leaves</.docs_link>
          </:description>
          <:actions>
            <.button
              id="start-recipient"
              variant="primary"
              phx-click={JS.push("start_recipient") |> JS.focus_first(to: "#ei-recipient-form-new")}
              disabled={not @enabled}
              {stop}
            >
              Add a recipient
            </.button>
          </:actions>
          <:form>
            <div id="ei-recipients-form" class={is_nil(@adding) && "hidden"}>
              <.key_form :if={@adding} adding={@adding} form={@form} open_file={@key_file} />
            </div>
          </:form>
          <:empty>
            <span id="no-ei-recipients">
              No recipients. A recipient shows here when an administrator adds it.
            </span>
          </:empty>

          <.table id="ei-recipient-list" rows={@streams.recipients}>
            <:col :let={{_id, recipient}} label="Recipient">
              <span class="text-fg">{recipient.name}</span>
              <span class="block font-mono text-[11px] text-fg-tertiary [overflow-wrap:anywhere]">
                {recipient.client_id}
              </span>
              <span
                :if={recipient.ends != :later}
                id={"ei-recipient-warning-#{recipient.id}"}
                data-ends={recipient.ends}
                class="mt-1 flex items-start gap-1.5 text-fg"
              >
                <.icon name="hero-exclamation-triangle" class="mt-0.5 size-4 shrink-0" />
                <span>{warning(recipient, stop == %{} or recipient.longer_before?)}</span>
              </span>
            </:col>
            <:col :let={{_id, recipient}} label="Keys">
              <span :if={recipient.keys == []} class="text-fg-tertiary">No keys</span>
              <span
                :for={key <- recipient.keys}
                id={"ei-key-#{key.kid}"}
                class="flex flex-wrap items-center gap-x-3 gap-y-1 py-0.5"
              >
                <span class="font-mono text-xs" title={key.kid}>{String.slice(key.kid, 0, 8)}</span>
                <span class="whitespace-nowrap text-xs">
                  {if key.ended, do: "ended", else: "ends"} {day(key.not_after)}
                </span>
                <.button
                  id={"remove-ei-key-#{key.kid}"}
                  variant="danger"
                  phx-click="remove_key"
                  phx-value-id={recipient.id}
                  phx-value-kid={key.kid}
                  data-confirm={"Remove the key #{String.slice(key.kid, 0, 8)} of #{recipient.name}? #{recipient.name} can no longer read with it, from the next read. You cannot undo this."}
                  class="btn-sm"
                >
                  Remove key
                </.button>
              </span>
            </:col>
            <:action :let={{_id, recipient}}>
              <.button
                id={"start-ei-key-#{recipient.id}"}
                phx-click={JS.push("start_key") |> JS.focus_first(to: "#ei-key-form-#{recipient.id}")}
                phx-value-id={recipient.id}
                disabled={not @enabled}
              >
                Add a key
              </.button>
              <.button
                id={"remove-ei-recipient-#{recipient.id}"}
                variant="danger"
                phx-click="remove_recipient"
                phx-value-id={recipient.id}
                data-confirm={removal(recipient, stop == %{})}
              >
                Remove recipient
              </.button>
            </:action>
          </.table>
        </.table_card>
      </.enterprise_off>

      <.table_card
        id="ei-exports"
        title="What applications let out"
        count={@export_count}
        search="search"
        query={@query}
      >
        <:description>
          A view leaves only when a contract of the application marks it for export. What leaves
          changes when a person approves a promotion. If the rollout then fails, what the deployment
          before it exports leaves again. Each recipient reads every view that
          leaves, and the business description of each application that exports one.
        </:description>
        <:empty>
          <span id="no-ei-exports">
            <%= if @query == "" do %>
              No applications in production. An application shows here after its first promotion.
            <% else %>
              No application in production has a name that holds "{@query}".
            <% end %>
          </span>
        </:empty>

        <.table id="ei-export-list" rows={@streams.exports}>
          <:col :let={{id, export}} label="Application">
            <.detail_toggle for={id} opens={opens(export)}>{export.application}</.detail_toggle>
          </:col>
          <:col :let={{_id, export}} label="Environment">
            <span class="font-mono">{export.environment}</span>
          </:col>
          <:col :let={{id, export}} label="State">
            <span id={"#{id}-state"} data-state={export.state}>
              <.badge kind={state_kind(state(export))} title={state_means(state(export))}>
                {state(export)}
              </.badge>
            </span>
          </:col>
          <:col :let={{id, export}} label="Views that leave">
            <span id={"#{id}-views"}>{leaving(export.views)}</span>
          </:col>
          <:detail :let={{id, export}}>
            <.export_detail id={id} export={export} />
          </:detail>
        </.table>
      </.table_card>
    </Layouts.app>
    """
  end

  attr :key, :map, required: true, doc: "as `Ehos.EiReads.pseudonym_key/1` gives it"

  # D-EI: the role offered a key that EHOS did not pin, so EHOS refuses the reads of its pods until a
  # person puts the old key back or accepts the new one. A key that was replaced before comes from a
  # pod that was not restarted, or from a Secret that holds an old copy again: EHOS never takes it.
  defp key_changed(assigns) do
    ~H"""
    <.notice
      id="ei-key-changed"
      kind={:error}
      class="space-y-3"
      data-acceptable={to_string(@key.acceptable?)}
    >
      <p>
        EHOS refused the last read, on {day(@key.offered_at)}. The role <code>ei</code>
        used another pseudonym key than the one that EHOS knows.
      </p>
      <dl class="space-y-1 text-xs">
        <div :for={
          {id, said, fingerprint} <- [
            {"ei-key-pinned", "The key that EHOS knows", @key.pinned},
            {"ei-key-offered", "The key that the role used", @key.offered}
          ]
        }>
          <dt class="inline">{said}, fingerprint:</dt>
          <dd id={id} class="inline font-mono [overflow-wrap:anywhere]">{fingerprint}</dd>
        </div>
      </dl>
      <%= if @key.acceptable? do %>
        <p>
          Look for the old key first: in the recovery kit, in the Secret that the role used before,
          and in the earlier revisions of Helm. If the chart's value
          <code>ei.pseudonymKey.existingSecret</code>
          changed, the old key is still in the earlier Secret. The old key has the fingerprint of the
          key that EHOS knows. The guide says how to take a key from each place, and has the command
          that prints the fingerprint of a key.
          <.docs_link path={key_guide()}>Back up the pseudonym key</.docs_link>
        </p>
        <p>
          If you find the old key, put it back and restart the role. Then nothing changes for the
          recipients. This notice stays until a recipient reads again. Do not accept the new key
          then.
        </p>
        <p>
          If the old key is lost, accept the new one. Every recipient then gets a new pseudonym for
          each person, so what it read before does not join with what it reads next. You cannot undo
          this. It needs no license.
        </p>
        <.button
          id="accept-ei-key"
          variant="danger"
          phx-click="accept_key"
          phx-value-fingerprint={@key.offered}
          data-confirm="Accept the new pseudonym key? Accept it only if the old key is lost. Every recipient gets a new pseudonym for each person, and must read every view again from the start. You cannot undo this."
        >
          Accept the new key
        </.button>
      <% else %>
        <p>EHOS replaced this key before, and does not take it again. There are two causes:</p>
        <ul class="list-disc space-y-1 pl-5">
          <li>
            A pod of the role still runs with it, because the role did not restart after the key
            changed. Restart the role.
          </li>
          <li>
            The Secret of the role holds it again, for example from an old copy. A restart then
            changes nothing. Put the key that EHOS takes now in the Secret, and restart the role.
          </li>
        </ul>
        <p>
          This notice stays until a recipient reads again. If the key that EHOS takes now is lost,
          give the role a new key.
          <.docs_link path={key_guide()}>Back up the pseudonym key</.docs_link>
        </p>
      <% end %>
    </.notice>
    """
  end

  attr :file, KeyFile, required: true

  # D-EI: the one time the private half is shown. It is in no address: the download is made in the
  # browser from the value of its button.
  defp key_file(assigns) do
    assigns =
      assign(assigns,
        json: assigns.file |> KeyFile.document() |> Jason.encode!(pretty: true),
        kid: String.slice(assigns.file.private_jwk["kid"], 0, 8)
      )

    ~H"""
    <%!-- The form that had the focus is gone, so the file takes it. The element is new for each key,
         and its name is the sentence alone: no screen reader reads the private half aloud. --%>
    <.notice
      id={"ei-key-file-#{@kid}"}
      role="group"
      tabindex="-1"
      aria-labelledby={"ei-key-file-#{@kid}-said"}
      phx-mounted={JS.focus()}
      class="focus-ring space-y-3"
    >
      <p id={"ei-key-file-#{@kid}-said"} role="status">
        Copy or download the key file of {@file.recipient_name} now. EHOS keeps no copy, and does not
        show it again. Give it to the recipient alone. Whoever holds it reads what the applications
        let out, until {day(@file.not_after)}.
      </p>
      <pre
        id="ei-key-file-json"
        class="max-h-64 overflow-auto rounded-md border border-line-faint bg-surface-1 p-3 font-mono text-xs"
      >{@json}</pre>
      <div class="flex flex-wrap gap-3">
        <.copy_button id={"copy-ei-key-file-#{@kid}"} value={@json} label="the key file">
          Copy key file
        </.copy_button>
        <.download_button
          id={"download-ei-key-file-#{@kid}"}
          value={@json}
          file={"ei-key-#{@kid}.json"}
          type="application/json"
        >
          Download key file
        </.download_button>
        <.button
          id="ei-key-file-done"
          phx-click={JS.push("done") |> JS.focus(to: "#start-recipient")}
        >
          Done
        </.button>
      </div>
    </.notice>
    """
  end

  attr :adding, :any, required: true, doc: "`:recipient`, or the recipient a key is added to"
  attr :form, :any, required: true
  attr :open_file, :any, required: true, doc: "the `KeyFile` that is still open, or nil"

  # Its first field takes the focus, so the browser brings the form into view from a low row. The
  # wrapper is new for each recipient, so the focus follows the choice. The button gives the focus to
  # a form that is open already, which is not mounted again.
  defp key_form(%{adding: :recipient} = assigns) do
    ~H"""
    <div id="ei-recipient-form-new" phx-mounted={JS.focus_first()}>
      <.form
        for={@form}
        id="ei-recipient-form"
        phx-submit="add_recipient"
        class="flex max-w-2xl flex-wrap items-start gap-3"
      >
        <.input
          field={@form[:name]}
          type="text"
          label="Name"
          placeholder="Empowered Intelligence"
          autocomplete="off"
          required
        />
        <.input
          field={@form[:days]}
          type="number"
          min="1"
          max="365"
          label="Days until its key ends"
          required
        />
        <div class="flex w-full gap-3">
          <.button
            id="add-ei-recipient"
            variant="primary"
            phx-disable-with="Adding..."
            data-confirm={replaces(@open_file)}
          >
            Add recipient
          </.button>
          <.button
            id="cancel-ei-recipient"
            type="button"
            phx-click={JS.push("cancel") |> JS.focus(to: "#start-recipient")}
          >
            Cancel
          </.button>
        </div>
      </.form>
    </div>
    """
  end

  defp key_form(assigns) do
    ~H"""
    <div id={"ei-key-form-#{@adding.id}"} phx-mounted={JS.focus_first()}>
      <.form for={@form} id="ei-key-form" phx-submit="add_key" class="max-w-2xl space-y-3">
        <p id="ei-key-form-explained" class="text-sm">
          A new key for {@adding.name}, which can have 2 keys at one time. Give it the new key file, then
          remove the old key. A key that ends later than every key it had before needs an Enterprise
          license.
        </p>
        <input type="hidden" name="key[id]" value={@adding.id} />
        <.input
          field={@form[:days]}
          type="number"
          min="1"
          max="365"
          label="Days until the key ends"
          required
        />
        <div class="flex gap-3">
          <.button
            id="add-ei-key"
            variant="primary"
            phx-disable-with="Adding..."
            data-confirm={replaces(@open_file)}
          >
            Add key
          </.button>
          <.button
            id="cancel-ei-key"
            type="button"
            phx-click={JS.push("cancel") |> JS.focus(to: "#start-ei-key-#{@adding.id}")}
          >
            Cancel
          </.button>
        </div>
      </.form>
    </div>
    """
  end

  # The question before a new key file takes the place of the one that is still open.
  defp replaces(nil), do: nil

  defp replaces(%KeyFile{recipient_name: name}) do
    "Make a new key file? It takes the place of the key file of #{name}, which is still open. EHOS " <>
      "does not show that one again. Copy or download it first."
  end

  attr :id, :string, required: true
  attr :export, :map, required: true

  defp export_detail(assigns) do
    ~H"""
    <div class="space-y-4 text-sm">
      <p :if={@export.state == "none"}>{state_means("No export")}</p>
      <div :if={@export.state == "paused"} id={"#{@id}-reasons"}>
        <p>
          {state_means("Paused")} The reasons:
        </p>
        <p :for={reason <- @export.reasons} class="font-mono text-xs">{reason}</p>
      </div>
      <div :if={@export.views != []} class="space-y-2">
        <h3 class="font-medium text-fg">These views leave</h3>
        <.ei_export_views :if={@export.values} id={"#{@id}-values"} views={@export.values} />
        <p :if={!@export.values} id={"#{@id}-unread"}>
          The values are not here yet. If they do not show, close the row and open it again.
        </p>
      </div>
      <div :if={@export.not_exported != []}>
        <h3 class="font-medium text-fg">These do not leave</h3>
        <ul class="mt-1 space-y-1">
          <li
            :for={left <- @export.not_exported}
            data-not-exported={left.name}
            data-reason={left.reason}
          >
            <span class="font-mono text-xs [overflow-wrap:anywhere]">{left.name}</span>
            {because(left.reason)}
          </li>
        </ul>
      </div>
    </div>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    socket
    |> assign(:page_title, "Empowered Intelligence")
    |> assign(:manages, Licensing.manages?(socket.assigns.current_scope))
    |> assign(:enabled, EiRecipients.enabled?())
    |> assign(values: %{}, key_file: nil)
    |> form_closed()
    |> exports("")
    |> read_key()
    |> read()
    |> then(&{:ok, &1})
  end

  # The exports of the applications whose name holds `query`, any case; all of them for an empty one.
  defp exports(socket, query) do
    case EiReads.exports(socket.assigns.current_scope) do
      {:ok, exports} ->
        needle = query |> String.trim() |> String.downcase()
        shown = Enum.filter(exports, &String.contains?(&1.application, needle))

        socket
        |> assign(query: query, export_count: length(shown))
        |> stream(:exports, Enum.map(shown, &with_values(&1, socket.assigns.values)),
          reset: true,
          dom_id: &"ei-export-#{&1.deployment}"
        )

      {:error, :forbidden} ->
        forbidden(socket)
    end
  end

  # The values of the views of an application are sent once a person opens its row, since one
  # document can hold thousands; `values` has those read so far, by deployment.
  defp with_values(export, values), do: Map.put(export, :values, values[export.deployment])

  defp opens(%{views: []}), do: %JS{}
  defp opens(%{deployment: id}), do: JS.push("open_export", value: %{id: id})

  defp form_closed(socket), do: assign(socket, adding: nil, form: nil)

  # The file of a key that was removed opens nothing, so the page stops asking a person to pass it on.
  defp with_live_file(socket, recipients) do
    kids = for recipient <- recipients, key <- recipient.keys, do: key.kid
    update(socket, :key_file, &if(&1 && &1.private_jwk["kid"] in kids, do: &1))
  end

  defp read_key(socket) do
    case EiReads.pseudonym_key(socket.assigns.current_scope) do
      {:ok, key} -> assign(socket, :pseudonym_key, key)
      {:error, :forbidden} -> forbidden(socket)
    end
  end

  defp read(socket) do
    case EiRecipients.list(socket.assigns.current_scope) do
      {:ok, recipients} ->
        now = Ehos.Clock.current().utc_now()

        socket
        |> with_live_file(recipients)
        |> assign(:recipient_count, length(recipients))
        |> stream(:recipients, Enum.map(recipients, &row(&1, now)),
          reset: true,
          dom_id: &"ei-recipient-#{&1.id}"
        )

      {:error, :forbidden} ->
        forbidden(socket)
    end
  end

  # The capability was removed since the page opened; one redirect answers every read refused so.
  defp forbidden(%{redirected: nil} = socket) do
    socket
    |> put_flash(:error, EiRecipientController.refusal(:forbidden))
    |> redirect(to: ~p"/")
  end

  defp forbidden(socket), do: socket

  defp row(recipient, now) do
    keys =
      for key <- recipient.keys, do: Map.put(key, :ended, DateTime.after?(now, key.not_after))

    reads_until = keys |> Enum.map(& &1.not_after) |> Enum.max(DateTime, fn -> nil end)

    Map.merge(recipient, %{
      keys: keys,
      reads_until: reads_until,
      ends: ends(reads_until, now),
      # A key removed since ended later, so one that ends later than those left needs no license.
      longer_before?: reads_until != nil and DateTime.after?(recipient.last_end, reads_until)
    })
  end

  defp ends(nil, _now), do: :ended

  defp ends(last, now) do
    cond do
      not DateTime.after?(last, now) -> :ended
      DateTime.diff(last, now) <= @warned_days * 86_400 -> :soon
      true -> :later
    end
  end

  @impl true
  def handle_event("start_recipient", _params, socket) do
    case Licensing.off(Features.empowered_intelligence_export()) do
      nil ->
        {:noreply, assign(socket, adding: :recipient, form: form(:recipient, %{"days" => @days}))}

      refused ->
        {:noreply, said(form_closed(socket), {:enterprise_required, refused})}
    end
  end

  def handle_event("start_key", %{"id" => id}, socket) do
    case recipient(socket, id) do
      nil ->
        {:noreply, socket |> form_closed() |> said(:not_found) |> read()}

      recipient ->
        {:noreply,
         assign(socket,
           adding: recipient,
           form: form(:key, %{"days" => offered_days(recipient)})
         )}
    end
  end

  def handle_event("search", %{"query" => query}, socket) when is_binary(query),
    do: {:noreply, exports(socket, query)}

  # A click that closes the row asks too, and then the values are there already.
  def handle_event("open_export", %{"id" => id}, socket)
      when is_binary(id) and not is_map_key(socket.assigns.values, id) do
    case EiReads.export(socket.assigns.current_scope, id) do
      {:ok, export, values} ->
        socket = update(socket, :values, &Map.put(&1, id, values))
        export = with_values(export, socket.assigns.values)
        {:noreply, stream_insert(socket, :exports, export, update_only: true)}

      # Another deployment is in force since the page read them.
      {:error, :not_found} ->
        {:noreply, exports(socket, socket.assigns.query)}

      {:error, :forbidden} ->
        {:noreply, forbidden(socket)}
    end
  end

  def handle_event("cancel", _params, socket), do: {:noreply, form_closed(socket)}
  def handle_event("done", _params, socket), do: {:noreply, assign(socket, :key_file, nil)}

  def handle_event("add_recipient", %{"recipient" => %{} = fields}, socket) do
    given = given(fields)
    asked = %{"name" => given["name"], "expiresInDays" => days(given["days"])}

    {:noreply,
     added(EiRecipients.add(socket.assigns.current_scope, asked), socket,
       form_of: {:recipient, given}
     )}
  end

  def handle_event("add_key", %{"key" => %{} = fields}, socket) do
    given = given(fields)
    asked = %{"expiresInDays" => days(given["days"])}

    {:noreply,
     added(EiRecipients.add_key(socket.assigns.current_scope, given["id"], asked), socket,
       form_of: {:key, given}
     )}
  end

  def handle_event("remove_key", %{"id" => id, "kid" => kid}, socket) do
    case EiRecipients.remove_key(socket.assigns.current_scope, id, kid) do
      {:ok, _key} ->
        {:noreply,
         socket
         |> form_closed()
         |> put_flash(:info, "You removed the key. No recipient reads with it any more.")
         |> read()}

      {:error, reason} ->
        {:noreply, socket |> form_closed() |> said(reason) |> read()}
    end
  end

  def handle_event("accept_key", %{"fingerprint" => fingerprint}, socket) do
    case EiReads.renew_pseudonym_key(socket.assigns.current_scope, fingerprint) do
      {:ok, key} ->
        {:noreply,
         socket
         |> assign(:pseudonym_key, key)
         |> put_flash(
           :info,
           "You accepted the new pseudonym key. Recipients can read again, with new pseudonyms."
         )
         |> read()}

      {:error, :forbidden} ->
        {:noreply, forbidden(socket)}

      {:error, reason} ->
        {:noreply,
         socket |> put_flash(:error, EiPseudonymKeyController.refusal(reason)) |> read_key()}
    end
  end

  def handle_event("remove_recipient", %{"id" => id}, socket) do
    case EiRecipients.remove(socket.assigns.current_scope, id) do
      {:ok, removed} ->
        {:noreply,
         socket
         |> form_closed()
         |> put_flash(:info, "You removed #{removed.name}. It can no longer read.")
         |> read()}

      {:error, reason} ->
        {:noreply, socket |> form_closed() |> said(reason) |> read()}
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp added({:ok, %KeyFile{} = file}, socket, _form) do
    socket |> clear_flash() |> form_closed() |> assign(:key_file, file) |> read()
  end

  # A wrong name or a wrong number of days is said under its field.
  defp added({:error, reason}, socket, form_of: {kind, given})
       when reason in [:invalid_name, :taken],
       do: assign(socket, :form, form(kind, given, name: EiRecipientController.refusal(reason)))

  defp added({:error, :invalid_expiry}, socket, form_of: {kind, given}),
    do:
      assign(
        socket,
        :form,
        form(kind, given,
          days: "A key works for 1 to 365 days. Give a whole number of days in that range."
        )
      )

  defp added({:error, reason}, socket, form_of: {kind, given}),
    do: socket |> assign(:form, form(kind, given)) |> said(reason)

  # Only the form's own fields, as strings: a crafted event can send anything.
  defp given(fields),
    do:
      for(
        {key, value} <- fields,
        key in ["id", "name", "days"],
        is_binary(value),
        into: %{},
        do: {key, value}
      )

  # As EHOS's API takes it, a whole number; anything else is refused there, and a missing one is
  # not 365 days.
  defp days(text) when is_binary(text) do
    case Integer.parse(text) do
      {days, ""} -> days
      _not_whole -> text
    end
  end

  defp days(nil), do: ""

  defp form(kind, params, errors \\ []),
    do: Forms.form(@types, Map.take(params, ["name", "days"]), as: as(kind), errors: errors)

  defp as(:recipient), do: :recipient
  defp as(:key), do: :key

  defp said(socket, {:enterprise_required, refused}),
    do: put_flash(socket, :error, EnterpriseRequired.sentence(refused, socket.assigns.manages))

  defp said(socket, reason), do: put_flash(socket, :error, EiRecipientController.refusal(reason))

  # The days the form of a new key offers: the most a key lives, or while the license is off, as
  # many whole days as end no later than every key the recipient had, which need none.
  defp offered_days(%{last_end: last}) do
    if last && Licensing.off(Features.empowered_intelligence_export()) do
      last |> DateTime.diff(Ehos.Clock.current().utc_now(), :day) |> max(1) |> Integer.to_string()
    else
      @days
    end
  end

  defp recipient(socket, id) do
    case EiRecipients.list(socket.assigns.current_scope) do
      {:ok, recipients} -> Enum.find(recipients, &(&1.id == id))
      {:error, :forbidden} -> nil
    end
  end

  # The question before a recipient is removed. `addable?` while the license lets a person add one.
  defp removal(recipient, addable?) do
    "Remove #{recipient.name}? None of its keys works any more, from the next read. It keeps " <>
      "what it read before. #{again(addable?)} You cannot undo this."
  end

  defp again(true = _addable?), do: "If you add it again, it gets other pseudonyms."

  defp again(false = _addable?),
    do:
      "If you add it again, it gets other pseudonyms. You cannot add it again until an " <>
        "Enterprise license allows it."

  # `extendable?` while the license lets a key end later than the last one.
  defp warning(%{ends: :soon, reads_until: last}, true = _extendable?),
    do: "Its last key ends on #{day(last)}. Add a key before that day, or it stops reading."

  defp warning(%{ends: :soon, reads_until: last}, false = _extendable?),
    do:
      "Its last key ends on #{day(last)}, and it then stops reading. A key that ends later needs " <>
        "an Enterprise license."

  defp warning(%{reads_until: nil}, _extendable?), do: "It has no key, so it cannot read."

  defp warning(%{reads_until: last}, _extendable?),
    do: "Its last key ended on #{day(last)}, so it cannot read."

  defp state(%{state: "paused"}), do: "Paused"
  defp state(%{state: "none"}), do: "No export"
  defp state(_export), do: "Exports"

  defp state_kind("Exports"), do: :accent
  defp state_kind("Paused"), do: :error
  defp state_kind(_nothing_leaves), do: :neutral

  defp state_means("Exports"),
    do:
      "Every recipient can read the views that leave, and the business description of the " <>
        "application."

  defp state_means("Paused"),
    do:
      "EHOS refused the export document of the current deployment, so no view and no business " <>
        "description of the application leaves. Recipients see that the export is paused, but not " <>
        "the reasons."

  defp state_means("No export"),
    do:
      "The current deployment has no export document, so nothing of the application leaves. A view " <>
        "leaves when a contract marks it for export, it has a table, and the check of the " <>
        "contracts accepts it."

  defp leaving([]), do: "None"

  defp leaving(views) do
    case Enum.count(views, & &1.document) do
      0 -> "#{length(views)}"
      documents -> "#{length(views)} (#{documents} also as documents)"
    end
  end

  # Why a view, or a field named `view.field`, does not leave (`Ehos.EiReads.exports/1`).
  defp because("no_table"), do: "It has no table, so no page of it can be read."
  defp because("refused"), do: "The check of the contracts refuses it."
  defp because("dropped"), do: "This EHOS does not know how the field should leave."
  defp because(_unsaid), do: "The export document gives no reason."

  # The part of the installation guide that says what the role needs.
  defp guide, do: "INSTALLING.md#looking-after-it"

  defp key_guide, do: "INSTALLING.md#back-up-the-pseudonym-key-of-the-role-ei"

  # The version that runs, which `ehosctl install` installs again with the option.
  defp turn_on, do: "ehosctl install --version #{Ehos.Version.version()} --ei"

  defp day(at), do: Calendar.strftime(at, "%-d %B %Y")
end
