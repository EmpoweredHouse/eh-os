defmodule EhosWeb.PersonLive.Settings do
  @moduledoc """
  Shows the tab Profile of a person's account (D-223, D-230), at `/account/profile`, where they
  change their name, email address and password. It opens only in sudo mode, a recent log-in.
  A change of address waits for both mailboxes (D-257): a link mailed to each opens this page at
  `/account/profile/confirm-email/<token>`, which shows the change and confirms it on a click, and
  a code from a people manager stands in for a lost old address.
  The tab Sign-ins is `EhosWeb.MySignInsLive`.
  """
  use EhosWeb, :live_view

  on_mount {EhosWeb.PersonAuth, :require_sudo_mode}
  on_mount {EhosWeb.ObjectHooks, :account}

  import EhosWeb.AccountComponents

  alias Ehos.Accounts
  alias Ehos.Mailer
  alias EhosWeb.Objects
  alias EhosWeb.PersonLive.Settings.Profile

  @impl true
  def render(assigns) do
    ~H"""
    <%!-- D-131: someone who may not open the console gets their settings bare, with a way back to
    their applications and out, as on their home page. --%>
    <Layouts.app
      flash={@flash}
      current_scope={if(@console?, do: @current_scope)}
      navigation={@navigation}
      log_in={@console?}
      theme_toggle={false}
    >
      <p :if={!@console?} class="flex gap-5 text-sm">
        <.link id="your-applications" navigate={~p"/"} class="underline">Your applications</.link>
        <.link id="log-out" href={~p"/people/log-out"} method="delete" class="underline">
          Sign out
        </.link>
      </p>
      <.account_frame object={@object} email={@current_email} active="profile" />

      <Profile.confirm_email_change
        :if={@confirming}
        change={@confirming.change}
        mailbox={@confirming.mailbox}
      />

      <Profile.profile
        name_form={@name_form}
        email_form={@email_form}
        password_form={@password_form}
        password?={@password?}
        current_email={@current_email}
        email_change={@email_change}
        code_form={@code_form}
        mail_enabled?={@mail_enabled?}
        trigger_submit={@trigger_submit}
        console?={@console?}
      />
    </Layouts.app>
    """
  end

  @impl true
  def mount(%{"token" => token}, session, socket) do
    # D-257: opening a link changes nothing; the person confirms the change on this page.
    case Accounts.email_change_link(socket.assigns.current_scope, token) do
      {:ok, {change, mailbox}} ->
        {:ok, socket} = mount(%{}, session, socket)

        {:ok, assign(socket, :confirming, %{change: change, mailbox: mailbox, token: token})}

      {:error, :invalid_link} ->
        {:ok,
         socket
         |> put_flash(:error, invalid_link_message())
         |> push_navigate(to: ~p"/account/profile")}
    end
  end

  def mount(_params, _session, socket) do
    person = socket.assigns.current_scope.person
    {held, socket} = EhosWeb.Authorize.held(socket)
    socket = assign(socket, :console?, EhosWeb.Authorize.console?(held))
    email_changeset = Accounts.change_person_email(person, %{}, validate_unique: false)
    password_changeset = Accounts.change_own_password(person, %{}, hash_password: false)

    socket =
      socket
      |> assign(:page_title, "Profile")
      |> assign(:current_email, person.email)
      |> assign(:name_form, to_form(Accounts.Person.name_changeset(person, %{})))
      |> assign(:email_form, to_form(email_changeset))
      |> assign(:password_form, to_form(password_changeset))
      |> assign(:password?, Accounts.password?(person))
      |> assign(:trigger_submit, false)
      |> assign(:mail_enabled?, Mailer.enabled?())
      |> assign(:confirming, nil)
      |> assign(:email_change, Accounts.email_change(socket.assigns.current_scope))
      |> assign(:code_form, code_form())

    {:ok, socket}
  end

  @impl true
  def handle_event("validate_email", params, socket) do
    %{"person" => person_params} = params

    email_form =
      socket.assigns.current_scope.person
      |> Accounts.change_person_email(person_params, validate_unique: false)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, email_form: email_form)}
  end

  # D-80: a person names themselves. D-39: only a string reaches the decision.
  def handle_event("update_name", params, socket) do
    name =
      case params do
        %{"person" => %{"name" => name}} when is_binary(name) -> name
        _malformed -> %{}
      end

    scope = socket.assigns.current_scope

    case Accounts.rename_person(scope, scope.person, name) do
      {:ok, person} ->
        {:noreply,
         socket
         |> update(:object, &%{&1 | title: Objects.account_title(person)})
         |> assign(:name_form, to_form(Accounts.Person.name_changeset(person, %{})))
         |> put_flash(:info, "You saved your name.")}

      {:error, %Ecto.Changeset{} = changeset} ->
        {:noreply, assign(socket, :name_form, to_form(changeset, action: :update))}

      {:error, reason} when reason in [:forbidden, :disabled] ->
        {:noreply, put_flash(socket, :error, "Sign in to change your name.")}
    end
  end

  # D-36: an email change is confirmed by mail, so without mail it cannot be made.
  def handle_event("update_email", params, socket) do
    if Mailer.enabled?(),
      do: update_email(params, socket),
      else: {:noreply, put_flash(socket, :error, no_mail_message())}
  end

  # A confirmation changes the address, so it asks for a recent log-in when it is made, not only
  # when the page opened.
  def handle_event(event, params, socket) when event in ["confirm_email", "confirm_email_code"] do
    if Accounts.sudo_mode?(socket.assigns.current_scope.person, -10),
      do: confirm(event, params, socket),
      else: {:noreply, reauthenticate(socket)}
  end

  def handle_event("validate_password", params, socket) do
    %{"person" => person_params} = params

    password_form =
      socket.assigns.current_scope.person
      |> Accounts.change_own_password(person_params, hash_password: false)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, password_form: password_form)}
  end

  def handle_event("update_password", params, socket) do
    %{"person" => person_params} = params
    person = socket.assigns.current_scope.person
    true = Accounts.sudo_mode?(person)

    # Validated only: the controller hashes once the current password is checked.
    case Accounts.change_own_password(person, person_params, hash_password: false) do
      %{valid?: true} = changeset ->
        {:noreply, assign(socket, trigger_submit: true, password_form: to_form(changeset))}

      changeset ->
        {:noreply, assign(socket, password_form: to_form(changeset, action: :insert))}
    end
  end

  defp confirm("confirm_email", _params, %{assigns: %{confirming: %{token: token}}} = socket) do
    socket.assigns.current_scope
    |> Accounts.confirm_email_change(token)
    |> email_confirmed(socket)
  end

  # Only the page a link opened confirms; the event from any other changes nothing.
  defp confirm("confirm_email", _params, socket), do: {:noreply, socket}

  # D-257: a code from a people manager stands in for the old address.
  defp confirm("confirm_email_code", params, socket) do
    code = Map.get(params, "code")
    change_id = Map.get(params, "change_id")

    case Accounts.confirm_email_change_with_code(socket.assigns.current_scope, change_id, code) do
      {:ok, {:waiting, change}} ->
        {:noreply,
         socket
         |> assign(email_change: change, code_form: code_form())
         |> put_flash(:info, waiting_message(change))}

      {:ok, {:changed, _person}} = changed ->
        email_confirmed(changed, socket)

      # The page may show a change that was replaced or confirmed since: show the one that waits.
      {:error, :no_change} ->
        {:noreply,
         socket
         |> assign(:email_change, Accounts.email_change(socket.assigns.current_scope))
         |> put_flash(:error, code_refusal(:no_change))}

      {:error, reason} ->
        {:noreply, put_flash(socket, :error, code_refusal(reason))}
    end
  end

  defp reauthenticate(socket) do
    socket
    |> put_flash(:error, "You must re-authenticate to access this page.")
    |> redirect(to: ~p"/people/reauthenticate")
  end

  defp email_confirmed({:ok, {:changed, _person}}, socket) do
    {:noreply,
     socket
     |> put_flash(:info, "You changed your email address.")
     |> push_navigate(to: ~p"/account/profile")}
  end

  defp email_confirmed({:ok, {:waiting, change}}, socket) do
    {:noreply,
     socket
     |> put_flash(:info, waiting_message(change))
     |> push_navigate(to: ~p"/account/profile")}
  end

  # The link was good, but someone has taken the address since it was sent.
  defp email_confirmed({:error, %Ecto.Changeset{}}, socket) do
    message = "EHOS did not change your email address. Another person uses that address now."
    {:noreply, socket |> put_flash(:error, message) |> push_navigate(to: ~p"/account/profile")}
  end

  defp email_confirmed({:error, :invalid_link}, socket) do
    {:noreply,
     socket
     |> put_flash(:error, invalid_link_message())
     |> push_navigate(to: ~p"/account/profile")}
  end

  defp waiting_message(%{old_confirmed?: false}),
    do:
      "You confirmed the change from the new address. Open the link that EHOS sent to your " <>
        "present address, or enter a code from a people manager."

  defp waiting_message(%{old_confirmed?: true}),
    do: "You confirmed the change with the code. Open the link that EHOS sent to the new address."

  defp code_refusal(:invalid_code),
    do:
      "EHOS did not accept the code. It is not valid, was used or has expired. Ask a people " <>
        "manager for a new code."

  defp code_refusal(:platform_administrator),
    do:
      "EHOS did not accept the code. You administer the platform, so only another " <>
        "administrator of the platform gives you a code."

  defp code_refusal(:no_change),
    do:
      "EHOS did not use the code. The change on this page no longer waits for it. If you " <>
        "asked for the change again, ask a people manager for a new code."

  defp code_refusal(%Ecto.Changeset{}),
    do: "EHOS did not change your email address. Another person uses that address now."

  defp invalid_link_message,
    do:
      "EHOS did not change your email address. The link is not valid or has expired. Ask for a new link."

  defp code_form, do: to_form(%{"code" => ""})

  defp no_mail_message,
    do: "You cannot change your email address here. This installation does not send email."

  defp update_email(params, socket) do
    %{"person" => person_params} = params
    scope = socket.assigns.current_scope
    true = Accounts.sudo_mode?(scope.person)

    case Accounts.request_email_change(
           scope,
           person_params,
           &url(~p"/account/profile/confirm-email/#{&1}")
         ) do
      {:ok, _person} ->
        info =
          "EHOS sent a link to your present address and a link to the new address. " <>
            "Open both links to confirm the change."

        {:noreply,
         socket
         |> assign(:email_change, Accounts.email_change(scope))
         |> put_flash(:info, info)}

      {:error, :not_mailed} ->
        {:noreply, put_flash(socket, :error, "EHOS could not send the link. Try again later.")}

      {:error, :disabled} ->
        message =
          "EHOS did not change your address. Your account is disabled. Ask someone who " <>
            "manages people to enable it."

        {:noreply, put_flash(socket, :error, message)}

      {:error, :too_many_links} ->
        message =
          "EHOS did not send the links. You asked to change your address 3 times in the last " <>
            "hour. Try again later."

        {:noreply, put_flash(socket, :error, message)}

      {:error, changeset} ->
        {:noreply, assign(socket, :email_form, to_form(changeset, action: :insert))}
    end
  end
end
