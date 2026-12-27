defmodule EhosWeb.PersonLive.Settings.SecondFactors do
  @moduledoc """
  A person's own second factors (D-257): the phones and passkeys they added, which they name again
  or remove, a new phone with its QR code, a new passkey, which the browser makes with the hook
  `Passkey`, and new recovery codes, each shown once. Every change needs a recent
  sign-in, with the second factor if they have one, and ends their other sessions. The first factor
  also needs their mailbox: the page shows that step alone first, the link it mails or a people
  manager's code, and the buttons that add a factor after it. After a factor is added, the session
  in use counts it as its second factor.

  It is the tab Second factor of the account, at `/account/second-factor`, and the link it mails
  opens it at `/account/second-factor/<token>`.
  """

  use EhosWeb, :live_view

  @server_code "The installation administrator's code comes with a new password, and you sign in again on each device."

  on_mount {EhosWeb.PersonAuth, :require_sudo_mode}
  on_mount {EhosWeb.ObjectHooks, :account}

  import EhosWeb.AccountComponents

  alias Ehos.Accounts

  @impl true
  def render(assigns) do
    ~H"""
    <%!-- D-131: someone who may not open the console gets their second factors bare, with a way
    back to their applications and out, as on their home page. --%>
    <Layouts.app
      flash={@flash}
      current_scope={if(@console?, do: @current_scope)}
      navigation={@navigation}
      log_in={@console?}
    >
      <p :if={!@console?} class="flex gap-5 text-sm">
        <.link id="your-applications" navigate={~p"/"} class="underline">Your applications</.link>
        <.link id="log-out" href={~p"/people/log-out"} method="delete" class="underline">
          Sign out
        </.link>
      </p>
      <.account_frame
        object={@object}
        email={@current_scope.person.email}
        active="second-factor"
      />
      <%!-- D-257 (#2952): while a day for the requirement is set, a person with no second
      factor reads it here. Before the day they can go on to where their sign-in was going; from
      the day this page is the only one, and they go on once they add a factor. --%>
      <.notice :if={@required_from} id="second-factor-required" class="flex gap-3">
        <.icon name="hero-shield-check" class="size-5 shrink-0 text-fg-tertiary" />
        <div class="space-y-2 text-sm">
          <p :if={@factors == [] and !@due?}>
            From {day(@required_from)}, EHOS requires a second factor of everyone. Add one now, or before that day. Until you add one, EHOS asks you at each sign-in.
          </p>
          <p :if={@factors == [] and @due?}>
            EHOS requires a second factor of everyone since {day(@required_from)}. Add a passkey or a phone to open the console and your applications.
          </p>
          <p :if={@factors != []}>
            You have a second factor. EHOS requires one of everyone from {day(@required_from)}, so you cannot remove your last one.
          </p>
          <p :if={@go_on}>
            <.link
              :if={@factors == [] and !@due?}
              id="second-factor-later"
              href={@go_on}
              class="underline"
            >
              Add one later
            </.link>
            <.link :if={@factors != []} id="second-factor-continue" href={@go_on} class="underline">
              Continue
            </.link>
          </p>
        </div>
      </.notice>
      <%!-- #2896: each second factor is a row of one list, so that a person sees that a new
      phone adds a row and the others stay. Another kind of factor is another row. --%>
      <.table_card id="second-factors" title="Second factors" count={length(@factors)}>
        <:description>
          With a second factor, EHOS asks for your passkey or a code from your phone after your password or a link from your mail. A stolen password alone then opens nothing. You can add several, and a passkey alone also signs you in.
        </:description>
        <:actions>
          <p
            :if={length(@factors) >= @limits.phones}
            id="phones-at-limit"
            class="text-sm text-fg-secondary"
          >
            You have {@limits.phones} second factors, the most EHOS accepts. Remove one to add another.
          </p>
          <.button
            :if={adding?(@mailbox_needed?, @phone, @passkey, @factors, @limits)}
            id="start-passkey"
            variant="primary"
            phx-click="start_passkey"
          >
            Add a passkey
          </.button>
          <.button
            :if={adding?(@mailbox_needed?, @phone, @passkey, @factors, @limits)}
            id="start-phone"
            phx-click="start_phone"
          >
            {if(phone?(@factors), do: "Add another phone", else: "Add a phone")}
          </.button>
        </:actions>
        <:notice :if={@recovery_codes}>
          <.notice id="recovery-codes">
            <p class="font-medium">Copy your recovery codes now. EHOS does not show them again.</p>
            <p class="mt-1 text-sm">
              Each code works once, in place of your passkey or a code from your phone. Keep them where you keep your passwords.
            </p>
            <ul class="mt-2 grid grid-cols-2 gap-1 font-mono text-sm">
              <li :for={code <- @recovery_codes}>{code}</li>
            </ul>
          </.notice>
        </:notice>
        <%!-- #2913: a first factor needs the mailbox, so this step shows alone, and the buttons
        that add a factor show after it. A stolen password alone then adds no factor. --%>
        <:notice :if={@mailbox_needed?}>
          <div id="mailbox-needed" class="max-w-xl text-sm">
            <p class="font-medium">First, show that you can open your mailbox.</p>
            <%!-- #2943: the mailed link works only in the session that asked for it, signed in
            with a password: someone who signed in with a forwarded mail adds no factor. --%>
            <p :if={@mail? and !@link_askable?} id="password-sign-in-needed" class="mt-1">
              You signed in with a link from your mail. To add your first passkey or phone, sign out, and sign in with your password. If you do not know your password, select Forgot your password? on the sign-in page, then sign in with the new password.
            </p>
            <p
              :if={@link_askable? and @link_refused == :another_session}
              id="link-another-session"
              class="mt-1"
            >
              EHOS did not accept the link. It works only in the browser where you asked for it. Open the link in that browser, or select Mail me a link here to get a new link.
            </p>
            <p :if={@link_askable? and @link_refused == :invalid_link} id="link-ended" class="mt-1">
              EHOS did not accept the link. It was used, it expired, or it is not for this account.
              <span :if={@mail?}>Select Mail me a link to get a new link.</span>
            </p>
            <p :if={@mail? and @link_askable?} class="mt-1">
              EHOS mails you a link. Open it in this browser. Then add a passkey or a phone.
            </p>
            <div :if={@mail? and @link_askable?} class="mt-2">
              <.button id="mail-link" phx-click="mail_link" phx-disable-with="Sending...">
                Mail me a link
              </.button>
            </div>
            <.form
              for={@code_form}
              id="mailbox-code-form"
              phx-submit="use_code"
              class={["max-w-xs", @mail? && "mt-4"]}
            >
              <p class={["mb-2", @mail? && "text-xs text-fg-tertiary"]}>
                {if(@mail?,
                  do: "If the installation administrator gave you a code, you can enter it instead.",
                  else:
                    "EHOS sends no mail here. Ask a people manager for a code, and enter it here. An administrator of the platform asks another administrator of the platform."
                )}
              </p>
              <.input
                field={@code_form[:code]}
                type="text"
                label="Code for your mailbox"
                autocomplete="off"
                spellcheck="false"
                required
              />
              <.button id="use-code" phx-disable-with="Checking...">Use the code</.button>
            </.form>
          </div>
        </:notice>
        <:notice :if={@factors == [] and @mailbox != nil and !@recovery_codes}>
          <p id="mailbox-shown" class="max-w-xl text-sm">
            You showed that you can open your mailbox. Now add a passkey or a phone.
          </p>
        </:notice>
        <:form :if={@phone}>
          <.new_phone phone={@phone} form={@phone_form} others?={phone?(@factors)} />
        </:form>
        <:form :if={@passkey}>
          <.new_passkey form={@passkey_form} />
        </:form>
        <:form :if={@renaming}>
          <.form
            for={to_form(%{"name" => @renaming.name}, as: "factor")}
            id={"rename-#{@renaming.id}"}
            phx-submit="rename"
            class="max-w-md"
          >
            <input type="hidden" name="factor[id]" value={@renaming.id} />
            <.input
              name="factor[name]"
              id={"factor-name-#{@renaming.id}"}
              value={@renaming.name}
              label={"Name of the #{noun(@renaming.kind)}"}
              type="text"
              required
            />
            <div class="flex gap-3">
              <.button variant="primary" phx-disable-with="Saving...">Save name</.button>
              <.button type="button" id="cancel-rename" phx-click="cancel">Cancel</.button>
            </div>
          </.form>
        </:form>
        <:empty>
          <span id="no-factors">
            No second factors. A phone or a passkey shows here when you add it.
          </span>
        </:empty>
        <.table id="factor-list" rows={@factors} row_id={&"factor-#{&1.id}"} align="middle">
          <:col :let={factor} label="Name">
            <span id={"factor-name-text-#{factor.id}"} class="text-fg">{factor.name}</span>
          </:col>
          <:col :let={factor} label="Kind">{kind(factor.kind)}</:col>
          <:col :let={factor} label="Added, UTC">
            <span class="whitespace-nowrap">
              {Calendar.strftime(factor.inserted_at, "%Y-%m-%d %H:%M")}
            </span>
          </:col>
          <:action :let={factor}>
            <.button
              id={"edit-name-#{factor.id}"}
              phx-click="edit_name"
              phx-value-id={factor.id}
              aria-label={"Rename the #{noun(factor.kind)} #{factor.name}"}
            >
              Rename
            </.button>
            <.button
              id={"remove-#{factor.id}"}
              variant="danger"
              aria-label={"Remove #{noun(factor.kind)} #{factor.name}"}
              phx-click="remove"
              phx-value-id={factor.id}
              data-confirm={"Remove the #{noun(factor.kind)} #{factor.name}? #{no_longer(factor.kind)} EHOS also signs out your other sessions and your terminals."}
            >
              Remove {noun(factor.kind)}
            </.button>
          </:action>
        </.table>
        <:foot :if={@factors != []}>
          <div id="recovery-codes-row" class="flex flex-wrap items-center justify-between gap-3">
            <div>
              <h3 class="text-[13.5px] font-medium text-fg">Recovery codes</h3>
              <p class="mt-0.5 text-xs text-fg-tertiary">
                Each code works once, in place of your passkey or a code from your phone. New codes end the old ones.
              </p>
            </div>
            <.button
              id="new-recovery-codes"
              phx-click="new_recovery_codes"
              data-confirm="Make new recovery codes? Your old codes stop working, and EHOS signs out your other sessions and your terminals."
            >
              Make new recovery codes
            </.button>
          </div>
        </:foot>
      </.table_card>
    </Layouts.app>
    """
  end

  attr :id, :string, required: true
  attr :qr, :map, required: true, doc: "the size of the QR code and the path of its dark modules"

  # Drawn with attributes, not the inline styles `EQRCode.svg/2` writes, which the console's
  # Content-Security-Policy refuses. A quiet zone of 2 modules, white in both themes.
  defp qr_code(assigns) do
    ~H"""
    <svg
      id={@id}
      viewBox={"-2 -2 #{@qr.size + 4} #{@qr.size + 4}"}
      class="my-3 size-48"
      shape-rendering="crispEdges"
      role="img"
      aria-label="QR code of the new phone's key"
    >
      <rect x="-2" y="-2" width={@qr.size + 4} height={@qr.size + 4} fill="#ffffff" />
      <path d={@qr.path} fill="#000000" />
    </svg>
    """
  end

  defp qr(uri) do
    %EQRCode.Matrix{matrix: matrix} = EQRCode.encode(uri)
    rows = Tuple.to_list(matrix)

    path =
      for {row, y} <- Enum.with_index(rows),
          {1, x} <- row |> Tuple.to_list() |> Enum.with_index(),
          into: "",
          do: "M#{x} #{y}h1v1h-1z"

    %{size: length(rows), path: path}
  end

  attr :phone, :map, required: true, doc: "the new phone's key and QR code"
  attr :form, Phoenix.HTML.Form, required: true
  attr :others?, :boolean, required: true, doc: "whether the person has a phone already"

  defp new_phone(assigns) do
    ~H"""
    <div id="new-phone" class="max-w-md">
      <p class="text-sm">
        Install an app that makes codes, such as an authenticator app, on the phone. Then scan this QR code with the app.
      </p>
      <p :if={@others?} id="other-phones-stay" class="mt-1 text-sm">
        Your other phones keep working.
      </p>
      <.qr_code id="phone-qr" qr={@phone.qr} />
      <p class="text-xs text-fg-tertiary">
        If you cannot scan it, enter this key in the app: <code id="phone-key">{@phone.key}</code>
      </p>
      <.form for={@form} id="phone_form" phx-submit="add_phone" class="mt-3">
        <.input
          field={@form[:name]}
          type="text"
          label="Name of the phone"
          placeholder="My phone"
          required
        />
        <.input
          field={@form[:code]}
          type="text"
          label="Code from your app"
          inputmode="numeric"
          autocomplete="one-time-code"
          required
        />
        <p class="mb-3 text-xs text-fg-tertiary">
          EHOS signs out your other sessions and your terminals when you add a phone.
        </p>
        <div class="flex gap-3">
          <.button variant="primary" phx-disable-with="Adding...">Add phone</.button>
          <.button type="button" id="cancel-phone" phx-click="cancel">Cancel</.button>
        </div>
      </.form>
    </div>
    """
  end

  attr :form, Phoenix.HTML.Form, required: true

  # D-257: the hook asks for the options on submit, has the browser make the passkey, and sends
  # its answer as "add_passkey"; this form posts nothing itself. A browser without passkeys shows
  # the sentence under it instead.
  defp new_passkey(assigns) do
    ~H"""
    <div id="new-passkey" class="max-w-md">
      <p class="text-sm">
        A passkey stays on this device, or in the password manager of your phone or your computer. Your device asks for your fingerprint, your face, its PIN or your USB security key each time.
      </p>
      <.notice id="passkey-shared-account" class="mt-3 flex gap-3">
        <.icon name="hero-exclamation-triangle" class="size-5 shrink-0 text-fg-tertiary" />
        <p>
          Do not add a passkey to an account of this computer that other people use too. Each person who can unlock that account can then sign in as you.
        </p>
      </.notice>
      <.form
        for={@form}
        id="passkey_form"
        phx-hook="Passkey"
        data-passkey="register"
        data-passkey-unsupported="passkey-unsupported"
        class="mt-3"
      >
        <.input
          field={@form[:name]}
          type="text"
          label="Name of the passkey"
          placeholder="My laptop"
          required
        />
        <p class="mb-3 text-xs text-fg-tertiary">
          EHOS signs out your other sessions and your terminals when you add a passkey.
        </p>
        <div class="flex gap-3">
          <.button variant="primary">Add passkey</.button>
          <.button type="button" id="cancel-passkey" phx-click="cancel">Cancel</.button>
        </div>
      </.form>
      <p id="passkey-unsupported" class="mt-3 text-sm" hidden>
        This browser cannot make a passkey. Use another browser, or add a phone.
      </p>
    </div>
    """
  end

  # What a row of the list says of a kind of factor, and calls it in its actions.
  defp kind(:totp), do: "Phone, with an app that makes codes"
  defp kind(:passkey), do: "Passkey"
  defp noun(:totp), do: "phone"
  defp noun(:passkey), do: "passkey"

  defp phone?(factors), do: Enum.any?(factors, &(&1.kind == :totp))

  # The buttons that add a factor: after the mailbox for a first one, below the limit, and while no
  # form to add one is open.
  defp adding?(mailbox_needed?, phone, passkey, factors, limits),
    do: !mailbox_needed? and !phone and !passkey and length(factors) < limits.phones

  defp no_longer(:totp), do: "EHOS no longer accepts its codes."
  defp no_longer(:passkey), do: "EHOS no longer accepts it."

  @impl true
  def mount(params, session, socket) do
    scope = socket.assigns.current_scope

    if Accounts.own_second_factors_changeable?(scope) do
      {held, socket} = EhosWeb.Authorize.held(socket)
      due? = Map.get(socket.assigns, :second_factor_due, false)

      {:ok,
       socket
       # D-257 (#2952): a session that the requirement leaves no other page shows this one bare.
       |> assign(:console?, !due? and EhosWeb.Authorize.console?(held))
       |> assign(:due?, due?)
       |> assign(:required_from, Accounts.second_factor_required_from())
       |> assign(:go_on, session["after_second_factor"] || if(due?, do: ~p"/"))
       |> assign(:page_title, "Second factor")
       |> assign(:keep, session["person_token"])
       |> assign_mailbox(scope, session["person_token"], params)
       |> assign(
         :link_askable?,
         Accounts.second_factor_link_askable?(scope, session["person_token"])
       )
       |> assign(:mail?, Ehos.Mailer.enabled?())
       |> assign(:code_form, to_form(%{}, as: "mailbox"))
       |> assign(:limits, Accounts.own_second_factor_limits())
       |> assign(:phone, nil)
       |> assign(:passkey, nil)
       |> assign(:renaming, nil)
       |> assign(:recovery_codes, nil)
       |> assign(:phone_form, to_form(%{}, as: "phone"))
       |> assign(:passkey_form, to_form(%{}, as: "passkey"))
       |> read()}
    else
      {:ok, sign_in_again(socket)}
    end
  end

  # D-257: the link the page mails opens it again with its token, in the session that asked for it
  # (#2943). In another session, or once it ended, the page says so at the step for the mailbox.
  defp assign_mailbox(socket, scope, keep, %{"token" => token}) do
    case Accounts.second_factor_link(scope, keep, token) do
      :ok -> assign(socket, mailbox: {:link, token}, link_refused: nil)
      {:error, refusal} -> assign(socket, mailbox: nil, link_refused: refusal)
    end
  end

  defp assign_mailbox(socket, _scope, _keep, _params),
    do: assign(socket, mailbox: nil, link_refused: nil)

  # A factor that is gone, removed in another tab, keeps no rename form open.
  defp read(socket) do
    factors = Accounts.list_own_second_factors(socket.assigns.current_scope)
    renaming = socket.assigns.renaming

    socket
    |> assign(:factors, factors)
    |> assign(:renaming, renaming && Enum.find(factors, &(&1.id == renaming.id)))
    |> assign(:mailbox_needed?, factors == [] and is_nil(socket.assigns.mailbox))
  end

  @impl true
  def handle_event("start_phone", _params, %{assigns: %{mailbox_needed?: true}} = socket),
    do: {:noreply, socket}

  def handle_event("start_phone", _params, socket) do
    %{secret: secret, uri: uri} =
      Accounts.new_phone(socket.assigns.current_scope, EhosWeb.Endpoint.host())

    phone = %{
      secret: secret,
      key: secret |> Base.encode32(padding: false) |> grouped(),
      qr: qr(uri)
    }

    {:noreply, assign(socket, phone: phone, passkey: nil, renaming: nil, recovery_codes: nil)}
  end

  # The challenge is made when the person submits the form, and kept here until the browser
  # answers: it never leaves the server but as the options.
  def handle_event("start_passkey", _params, %{assigns: %{mailbox_needed?: true}} = socket),
    do: {:noreply, socket}

  def handle_event("start_passkey", _params, socket),
    do:
      {:noreply,
       assign(socket, passkey: %{challenge: nil}, phone: nil, renaming: nil, recovery_codes: nil)}

  def handle_event("passkey_options", _params, %{assigns: %{passkey: %{}}} = socket) do
    {challenge, options} =
      Accounts.new_passkey(socket.assigns.current_scope, EhosWeb.Passkeys.relying_party())

    {:reply, %{options: options}, assign(socket, :passkey, %{challenge: challenge})}
  end

  def handle_event("passkey_options", _params, socket), do: {:reply, %{}, socket}

  def handle_event("passkey_failed", %{"name" => name}, socket),
    do: {:noreply, put_flash(socket, :error, EhosWeb.Passkeys.failed(name))}

  def handle_event(
        "add_passkey",
        %{} = params,
        %{assigns: %{passkey: %{challenge: %{}}}} = socket
      ) do
    %{current_scope: scope, passkey: %{challenge: challenge}, keep: keep} = socket.assigns

    added =
      {challenge, params["name"],
       Map.take(params, ~w(attestation_object client_data_json transports))}

    case Accounts.add_own_passkey(scope, added, socket.assigns.mailbox, keep) do
      {:ok, %{recovery_codes: codes, ended: ended}} ->
        :ok = EhosWeb.PersonAuth.disconnect_sessions(ended)

        {:noreply,
         socket
         |> assign(passkey: nil, recovery_codes: codes, mailbox: nil)
         |> assign(:current_scope, with_second_factor(scope, :passkey))
         |> assign(:passkey_form, to_form(%{}, as: "passkey"))
         |> put_flash(:info, "You added the passkey #{String.trim(params["name"] || "")}.")
         |> read()}

      {:error, refusal} ->
        {:noreply,
         socket
         |> assign(:passkey, %{challenge: nil})
         |> assign(:passkey_form, to_form(Map.take(params, ["name"]), as: "passkey"))
         |> link_dropped(refusal)
         |> refused(refusal, "passkey")}
    end
  end

  def handle_event("add_passkey", _params, socket), do: {:noreply, socket}

  def handle_event("edit_name", %{"id" => id}, socket) do
    renaming = Enum.find(socket.assigns.factors, &(&1.id == id))
    {:noreply, assign(socket, renaming: renaming, phone: nil, passkey: nil)}
  end

  def handle_event("cancel", _params, socket),
    do: {:noreply, assign(socket, renaming: nil, phone: nil, passkey: nil)}

  def handle_event("add_phone", %{"phone" => params}, %{assigns: %{phone: %{}}} = socket)
      when is_map(params) do
    %{current_scope: scope, phone: phone, keep: keep} = socket.assigns
    added = {phone.secret, params["name"], params["code"]}

    case Accounts.add_own_phone(scope, added, socket.assigns.mailbox, keep) do
      {:ok, %{recovery_codes: codes, ended: ended}} ->
        :ok = EhosWeb.PersonAuth.disconnect_sessions(ended)

        {:noreply,
         socket
         |> assign(phone: nil, recovery_codes: codes, mailbox: nil)
         |> assign(:current_scope, with_second_factor(scope, :totp))
         |> assign(:phone_form, to_form(%{}, as: "phone"))
         |> put_flash(:info, "You added the phone #{String.trim(params["name"] || "")}.")
         |> read()}

      {:error, refusal} ->
        {:noreply,
         socket
         |> assign(:phone_form, to_form(Map.delete(params, "code"), as: "phone"))
         |> link_dropped(refusal)
         |> refused(refusal)}
    end
  end

  def handle_event("add_phone", _params, socket), do: {:noreply, socket}

  def handle_event("mail_link", _params, socket) do
    url_fun = &url(~p"/account/second-factor/#{&1}")

    %{current_scope: scope, keep: keep} = socket.assigns

    case Accounts.request_second_factor_link(scope, keep, url_fun) do
      :ok ->
        {:noreply,
         socket
         |> assign(:link_refused, nil)
         |> put_flash(
           :info,
           "EHOS mailed you a link. Open it in this browser within " <>
             "#{socket.assigns.limits.link_minutes} minutes."
         )}

      {:error, refusal} ->
        {:noreply, refused(socket, refusal)}
    end
  end

  # #2913: a valid code counts as the mailbox, as the link does, until the factor is added. It is
  # checked here and used then.
  def handle_event("use_code", %{"mailbox" => %{"code" => typed}}, socket)
      when is_binary(typed) do
    case Accounts.check_second_factor_code(socket.assigns.current_scope, typed) do
      :ok ->
        {:noreply,
         socket
         |> assign(:mailbox, {:code, typed})
         |> assign(:code_form, to_form(%{}, as: "mailbox"))
         |> read()}

      {:error, refusal} ->
        {:noreply, code_refused(socket, refusal)}
    end
  end

  def handle_event("rename", %{"factor" => %{"id" => id, "name" => name}}, socket) do
    case Accounts.rename_own_second_factor(socket.assigns.current_scope, id, name) do
      {:ok, factor} ->
        {:noreply,
         socket
         |> assign(:renaming, nil)
         |> put_flash(:info, "You named the #{noun(factor.kind)} #{factor.name}.")
         |> read()}

      {:error, refusal} ->
        {:noreply, refused(socket, refusal, noun_of(socket, id))}
    end
  end

  def handle_event("remove", %{"id" => id}, socket) do
    %{current_scope: scope, keep: keep} = socket.assigns

    case Accounts.remove_own_second_factor(scope, id, keep) do
      {:ok, %{ended: ended, last: last, kind: kind}} ->
        :ok = EhosWeb.PersonAuth.disconnect_sessions(ended)

        {:noreply,
         socket
         |> assign(recovery_codes: nil, renaming: nil)
         |> put_flash(:info, removed(kind, last))
         |> read()}

      {:error, refusal} ->
        {:noreply, refused(socket, refusal)}
    end
  end

  def handle_event("new_recovery_codes", _params, socket) do
    %{current_scope: scope, keep: keep} = socket.assigns

    case Accounts.new_own_recovery_codes(scope, keep) do
      {:ok, %{recovery_codes: codes, ended: ended}} ->
        :ok = EhosWeb.PersonAuth.disconnect_sessions(ended)
        {:noreply, assign(socket, :recovery_codes, codes)}

      {:error, refusal} ->
        {:noreply, refused(socket, refusal)}
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  defp code_refused(socket, :sign_in_again), do: sign_in_again(socket)
  defp code_refused(socket, :has_second_factor), do: refused(socket, :has_second_factor) |> read()

  defp code_refused(socket, :invalid_code),
    do:
      put_flash(
        socket,
        :error,
        "EHOS did not accept the code. It is not correct, it was used, or it ended. " <>
          new_code(socket.assigns.mail?)
      )

  defp code_refused(socket, :platform_administrator),
    do:
      put_flash(
        socket,
        :error,
        "EHOS did not accept the code. A person who is not an administrator of the platform gave it to you. " <>
          administrator_code(socket.assigns.mail?)
      )

  defp code_refused(socket, {:too_many_attempts, retry_after_ms}),
    do:
      put_flash(
        socket,
        :error,
        "EHOS did not check the code. You entered too many codes. Try again in #{minutes(retry_after_ms)}."
      )

  # A people manager gives a code only where EHOS sends no mail. The installation administrator's
  # code comes with a new password: the command on the server also ends the person's sessions.
  defp new_code(true),
    do:
      "Use the link that EHOS mails you, or ask the installation administrator. " <> @server_code

  defp new_code(false),
    do:
      "Ask a people manager for a new code. An administrator of the platform asks another administrator of the platform."

  defp administrator_code(true), do: "Use the link that EHOS mails you."

  defp administrator_code(false),
    do:
      "Ask another administrator of the platform, or the installation administrator. " <>
        @server_code

  defp minutes(ms) when ms <= 60_000, do: "1 minute"
  defp minutes(ms), do: "#{div(ms + 59_999, 60_000)} minutes"

  # A link or a code that ended meanwhile, or a code that no longer stands in for a person who
  # became an administrator of the platform: the page asks for the mailbox again.
  defp link_dropped(socket, refusal) when refusal in [:mailbox_required, :platform_administrator],
    do: socket |> assign(mailbox: nil, phone: nil, passkey: nil) |> read()

  defp link_dropped(socket, _refusal), do: socket

  # The session in use now counts the factor just given, as `Ehos.Accounts.add_own_phone/4` and
  # `Ehos.Accounts.add_own_passkey/4` keep it.
  defp with_second_factor(%{person: person} = scope, kind) do
    now = DateTime.truncate(DateTime.utc_now(), :second)
    factors = %{person.factors | second: kind, second_at: now}
    %{scope | person: %{person | factors: factors}}
  end

  defp removed(kind, true),
    do:
      "You removed your last #{noun(kind)}. EHOS no longer asks for a second factor, and your recovery codes end."

  defp removed(kind, false), do: "You removed the #{noun(kind)}. #{no_longer(kind)}"

  # The noun of a listed factor, for a refusal that names it.
  defp noun_of(socket, id) do
    case Enum.find(socket.assigns.factors, &(&1.id == id)) do
      %{kind: kind} -> noun(kind)
      nil -> "second factor"
    end
  end

  # `noun` names the factor the refusal is about: what the person was adding, or a listed one.
  defp refused(socket, refusal, noun \\ "phone")

  defp refused(socket, :sign_in_again, _noun), do: sign_in_again(socket)

  # A factor that another tab removed: the list is read again, so its row and form go.
  defp refused(socket, :not_found, _noun),
    do: socket |> put_flash(:error, message(:not_found, socket.assigns.limits)) |> read()

  defp refused(socket, %Ecto.Changeset{}, noun),
    do:
      put_flash(
        socket,
        :error,
        "Give the #{noun} a name of #{socket.assigns.limits.name_length} characters or fewer."
      )

  defp refused(socket, refusal, noun),
    do: put_flash(socket, :error, message(refusal, socket.assigns.limits, noun))

  defp message(:invalid_code, _limits, _noun),
    do:
      "EHOS did not add the phone. The code is not correct. Enter the code that your app shows now."

  defp message(:invalid_passkey, _limits, _noun),
    do:
      "EHOS did not add the passkey. Its device did not ask for your fingerprint, your face or a PIN, or the passkey was made for another address. Try again, or use another device."

  defp message(:known_passkey, _limits, _noun),
    do: "EHOS did not add the passkey. You have this passkey already."

  defp message(:mailbox_required, _limits, noun),
    do:
      "EHOS did not add the #{noun}. The link or the code ended. Show again that you can open your mailbox, below."

  defp message(:platform_administrator, _limits, noun),
    do:
      "EHOS did not add the #{noun}. A person who is not an administrator of the platform gave you the code. Show again that you can open your mailbox, below."

  defp message(refusal, limits, _noun), do: message(refusal, limits)

  defp message(:wrong_key, _limits),
    do:
      "EHOS did not add the phone. This installation runs with another key of second factors than the one its database was made with. Tell the installation administrator."

  defp message(:too_many_factors, limits),
    do:
      "EHOS did not add the second factor. You have #{limits.phones} second factors. Remove one first."

  defp message(:too_many_links, limits),
    do:
      "EHOS did not mail a link. You asked for #{limits.links_an_hour} links in the last hour. Use one of them, or try again later."

  defp message(:password_sign_in_required, _limits),
    do:
      "EHOS did not mail a link. You signed in with a link from your mail. Sign out, and sign in with your password to add your first passkey or phone."

  defp message(:mail_required, _limits),
    do:
      "EHOS sends no mail here. Ask a people manager for a code, and enter it here. An administrator of the platform asks another administrator of the platform."

  defp message(:has_second_factor, _limits),
    do: "You have a second factor already. Add another one without a link."

  defp message(:not_mailed, _limits),
    do:
      "EHOS could not send the mail. Try again later, or ask the installation administrator for a code. " <>
        @server_code

  defp message(:not_found, _limits),
    do: "This second factor is not one of yours. Reload the page."

  defp message(:second_factor_required, _limits),
    do:
      "EHOS did not remove your last second factor. EHOS requires a second factor of everyone, so add another one first."

  defp message(:no_second_factor, _limits),
    do:
      "You have no second factor. Add a phone or a passkey first: EHOS then makes your recovery codes."

  defp sign_in_again(socket) do
    socket
    |> put_flash(:error, "Sign in again to change your second factor.")
    |> redirect(to: ~p"/people/reauthenticate")
  end

  defp day(date), do: Calendar.strftime(date, "%-d %B %Y")

  defp grouped(key), do: key |> String.graphemes() |> Enum.chunk_every(4) |> Enum.join(" ")
end
