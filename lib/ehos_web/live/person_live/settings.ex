defmodule EhosWeb.PersonLive.Settings do
  @moduledoc """
  Shows two tabs of a person's account (D-223): Profile, where they change their name, email
  address and password, and Sign-ins, where they sign out a terminal or end an AI assistant's
  sign-in. `?tab=sign-ins` opens Sign-ins. It opens only in sudo mode, a recent log-in.
  """
  use EhosWeb, :live_view

  on_mount {EhosWeb.PersonAuth, :require_sudo_mode}
  on_mount {EhosWeb.ObjectHooks, :account}

  import EhosWeb.AccountComponents

  alias Ehos.Accounts
  alias Ehos.Mailer
  alias EhosWeb.Objects
  alias EhosWeb.PersonLive.Settings.Profile
  alias EhosWeb.PersonLive.Settings.SignIns

  @tabs ~w(profile sign-ins)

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
      theme_toggle={@tab != "profile"}
    >
      <p :if={!@console?} class="flex gap-5 text-sm">
        <.link id="your-applications" navigate={~p"/"} class="underline">Your applications</.link>
        <.link id="log-out" href={~p"/people/log-out"} method="delete" class="underline">
          Sign out
        </.link>
      </p>
      <.account_frame object={@object} email={@current_email} active={@tab} />

      <Profile.profile
        :if={@tab == "profile"}
        name_form={@name_form}
        email_form={@email_form}
        password_form={@password_form}
        current_email={@current_email}
        mail_enabled?={@mail_enabled?}
        trigger_submit={@trigger_submit}
        console?={@console?}
      />
      <SignIns.sign_ins
        :if={@tab == "sign-ins"}
        terminals={@streams.terminals}
        terminal_count={@terminal_count}
        assistant_sign_ins={@streams.assistant_sign_ins}
        assistant_count={@assistant_count}
        console?={@console?}
      />
    </Layouts.app>
    """
  end

  @impl true
  def mount(%{"token" => token}, _session, socket) do
    socket =
      case Accounts.update_person_email(socket.assigns.current_scope, token) do
        {:ok, _person} ->
          put_flash(socket, :info, "You changed your email address.")

        # The link was good, but someone has taken the address since it was sent.
        {:error, %Ecto.Changeset{}} ->
          message =
            "EHOS did not change your email address. Another person uses that address now."

          put_flash(socket, :error, message)

        {:error, :invalid_link} ->
          put_flash(
            socket,
            :error,
            "EHOS did not change your email address. The link is not valid or has expired. Ask for a new link."
          )
      end

    {:ok, push_navigate(socket, to: ~p"/people/settings")}
  end

  def mount(_params, _session, socket) do
    person = socket.assigns.current_scope.person
    {held, socket} = EhosWeb.Authorize.held(socket)
    socket = assign(socket, :console?, EhosWeb.Authorize.console?(held))
    email_changeset = Accounts.change_person_email(person, %{}, validate_unique: false)
    password_changeset = Accounts.change_person_password(person, %{}, hash_password: false)

    socket =
      socket
      |> update(:object, &patch_tabs/1)
      |> assign(:tab, "profile")
      |> assign(:current_email, person.email)
      |> assign(:name_form, to_form(Accounts.Person.name_changeset(person, %{})))
      |> assign(:email_form, to_form(email_changeset))
      |> assign(:password_form, to_form(password_changeset))
      |> assign(:trigger_submit, false)
      |> assign(:mail_enabled?, Mailer.enabled?())
      |> assign(terminal_count: 0, assistant_count: 0)
      |> stream(:terminals, [])
      |> stream(:assistant_sign_ins, [])

    {:ok, socket}
  end

  # Profile and Sign-ins are tabs of this page, so a tab moves between them without a new page.
  defp patch_tabs(object) do
    tabs = for tab <- object.tabs, do: Map.put(tab, :patch, tab.id in @tabs)
    %{object | tabs: tabs}
  end

  # The sign-ins are read each time their tab is shown: LiveView drops a stream's rows after a
  # render, so the rows read for a tab not shown would be gone once the tab is.
  @impl true
  def handle_params(%{"tab" => "sign-ins"}, _uri, socket),
    do: {:noreply, socket |> assign(tab: "sign-ins", page_title: "Sign-ins") |> SignIns.read()}

  def handle_params(_params, _uri, socket),
    do: {:noreply, assign(socket, tab: "profile", page_title: "Profile")}

  @impl true
  def handle_event("sign_out_terminal", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, SignIns.sign_out_terminal(socket, id)}

  def handle_event("sign_out_terminal", _params, socket), do: {:noreply, socket}

  def handle_event("end_assistant_sign_in", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, SignIns.end_assistant_sign_in(socket, id)}

  def handle_event("end_assistant_sign_in", _params, socket), do: {:noreply, socket}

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

  def handle_event("validate_password", params, socket) do
    %{"person" => person_params} = params

    password_form =
      socket.assigns.current_scope.person
      |> Accounts.change_person_password(person_params, hash_password: false)
      |> Map.put(:action, :validate)
      |> to_form()

    {:noreply, assign(socket, password_form: password_form)}
  end

  def handle_event("update_password", params, socket) do
    %{"person" => person_params} = params
    person = socket.assigns.current_scope.person
    true = Accounts.sudo_mode?(person)

    case Accounts.change_person_password(person, person_params) do
      %{valid?: true} = changeset ->
        {:noreply, assign(socket, trigger_submit: true, password_form: to_form(changeset))}

      changeset ->
        {:noreply, assign(socket, password_form: to_form(changeset, action: :insert))}
    end
  end

  defp no_mail_message,
    do: "You cannot change your email address here. This installation does not send email."

  defp update_email(params, socket) do
    %{"person" => person_params} = params
    scope = socket.assigns.current_scope
    true = Accounts.sudo_mode?(scope.person)

    case Accounts.request_email_change(
           scope,
           person_params,
           &url(~p"/people/settings/confirm-email/#{&1}")
         ) do
      {:ok, _person} ->
        info = "EHOS sent a link to the new address. Open the link to confirm the change."
        {:noreply, socket |> put_flash(:info, info)}

      {:error, :not_mailed} ->
        {:noreply, put_flash(socket, :error, "EHOS could not send the link. Try again later.")}

      {:error, changeset} ->
        {:noreply, assign(socket, :email_form, to_form(changeset, action: :insert))}
    end
  end
end
