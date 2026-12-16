defmodule EhosWeb.ApplicationSecretsLive do
  @moduledoc """
  The tab Secrets of an application (D-103), at
  `/applications/:name/secrets?environment=<name>`: the secrets of one environment, picked above
  them, the first the reader may see when the address names none. Whoever manages or deploys the
  application there sees the list; whoever manages them there sets one on a form of its own
  (`&set=secret`), which never keeps the value, and deletes one.

  The list is read again when a deployment of the application there moves.
  """

  use EhosWeb, :live_view

  use EhosWeb.Authorize,
    capability: ["ehos.application.register", "ehos.application.deploy"],
    scope: :within_application

  on_mount {EhosWeb.ObjectHooks, :application}

  import EhosWeb.ApplicationLive.Frame
  import EhosWeb.ApplicationLive.Secrets

  alias Ehos.Deployments
  alias EhosWeb.ApplicationLive.Tabs

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.application_frame
        object={@object}
        application={@application}
        active="secrets"
        builds?={@builds? or @by_hand?}
        previews?={@previews?}
        sentence="This page shows the secrets in each environment, and their versions."
      />

      <nav id="secrets-environments" aria-label="Environment" class="flex flex-wrap gap-2">
        <.link
          :for={environment <- @tabs}
          id={"secrets-environment-#{environment.name}"}
          patch={~p"/applications/#{@application.name}/secrets?#{[environment: environment.name]}"}
          aria-current={@environment && environment.id == @environment.id && "page"}
          class={[
            "rounded-sm border px-2.5 py-1 font-mono text-[12.5px]",
            if(@environment && environment.id == @environment.id,
              do: "border-accent-border text-fg",
              else: "border-line-faint text-fg-secondary hover:text-fg"
            )
          ]}
        >
          {environment.name}
        </.link>
      </nav>

      <p :if={is_nil(@environment)} id="secrets-no-environment" class="text-sm">
        No environments that you can see. The secrets of {@application.name} show here for each
        environment where you manage its secrets or deploy it.
      </p>

      <p :if={@environment && is_nil(@secrets)} id="secrets-not-yours" class="text-sm">
        You cannot see the secrets of {@application.name} in {@environment.name}. This needs
        ehos.secret.manage or ehos.application.deploy there. Pick another environment, or ask an
        administrator for a role binding.
      </p>

      <.secrets
        :if={@environment && @secrets}
        application={@application}
        environment={@environment}
        secrets={@secrets}
        manage?={@secrets_manage?}
        form={if(@setting == :secret, do: @secret_form)}
      />
    </Layouts.app>
    """
  end

  @impl true
  # D-230: the tab, for whoever manages or deploys within the application, as
  # EhosWeb.ObjectHooks answered it; anyone else goes to the Overview, with no refusal recorded.
  def mount(_params, _session, socket) do
    if Enum.any?(socket.assigns.object.tabs, &(&1.id == "secrets")),
      do:
        {:ok,
         socket
         |> Tabs.assign_environments()
         |> Tabs.assign_frame()
         |> Tabs.listen([{:application, socket.assigns.application.id}])
         |> assign(environment: nil, secrets: nil, secrets_manage?: false)
         |> assign(setting: nil, secret_form: empty_secret_form(), gathered: nil)},
      else: {:ok, Tabs.to_overview(socket)}
  end

  @impl true
  # D-230: `?environment=` picks the environment of the secrets; one the reader may not see is
  # not named as one that exists.
  def handle_params(%{"environment" => name} = params, _uri, socket) when is_binary(name) do
    case Enum.find(socket.assigns.tabs, &(&1.name == name)) do
      nil ->
        {:noreply,
         socket
         |> put_flash(:error, "You cannot see #{socket.assigns.application.name} in #{name}.")
         |> Tabs.to_overview()}

      environment ->
        {:noreply, socket |> gather(environment) |> setting(params)}
    end
  end

  # Without one, the first environment the reader may see.
  def handle_params(params, _uri, socket) do
    case socket.assigns.tabs do
      [first | _] -> {:noreply, socket |> gather(first) |> setting(params)}
      [] -> {:noreply, assign(socket, environment: nil, secrets: nil, setting: nil)}
    end
  end

  # #506: once a value is set, the secrets are read again inside the event's guard, and the patch
  # the event asks for, which runs in the same message, does not read them again outside: a crash
  # there would end the view with the event, value and all, as its crash report's last message.
  defp gather(%{assigns: %{gathered: id}} = socket, %{id: id}), do: assign(socket, :gathered, nil)
  defp gather(%{assigns: %{gathered: nil}} = socket, environment), do: read(socket, environment)

  # Still in the message that set a value, the secrets are read inside the guard too, as when a
  # binding removed meanwhile leads the page elsewhere.
  defp gather(socket, environment) do
    {:noreply, socket} =
      Tabs.guard_secret_event(socket, fn -> {:noreply, read(socket, environment)} end)

    if socket.redirected, do: socket, else: assign(socket, :gathered, nil)
  end

  # The secrets of the environment, read again, and nothing else of its page (#2375).
  defp read(socket, environment) do
    %{current_scope: scope, application: application} = socket.assigns

    if Deployments.reads_history?(scope, application, environment),
      do: socket |> assign_secrets(application, environment) |> assign(:environment, environment),
      else: Tabs.no_longer_visible(socket, environment)
  end

  # `set=secret` opens a secret's form in place of the list's head, for whoever may set it there,
  # each time emptied. #688: for anyone else, the form's address is the list's.
  defp setting(socket, params) do
    setting =
      case {params["set"], socket.assigns} do
        {"secret", %{environment: %{}, secrets_manage?: true}} -> :secret
        _none -> nil
      end

    socket
    |> assign(setting: setting, secret_form: empty_secret_form())
    |> unoffered(is_binary(params["set"]) and is_nil(setting))
  end

  defp unoffered(%{redirected: nil, assigns: %{environment: %{} = environment}} = socket, true),
    do: back_to_list(socket, environment)

  defp unoffered(socket, _offered_or_redirected), do: socket

  # Back to a list just read: the patch, in the same message, is told not to read it again,
  # outside the event's guard (#506) and for nothing (#699). Where reading it led elsewhere, what
  # that leads to reads under the guard instead.
  defp back_to_list(%{redirected: nil} = socket, environment) do
    socket
    |> assign(:gathered, environment.id)
    |> push_patch(to: address(socket, environment))
  end

  defp back_to_list(socket, _environment), do: marked_if_redirected(socket)

  defp address(%{assigns: %{application: application}}, environment),
    do: ~p"/applications/#{application.name}/secrets?#{[environment: environment.name]}"

  defp marked_if_redirected(%{redirected: nil} = socket), do: socket
  defp marked_if_redirected(socket), do: assign(socket, :gathered, :redirected)

  @impl true
  # A deployment of the application moved there: the secrets it uses may be in use no longer.
  def handle_info({Deployments, :moved, deployment}, socket) do
    case socket.assigns do
      %{environment: %{id: id} = environment} when id == deployment.environment_id ->
        {:noreply, read(socket, environment)}

      _other ->
        {:noreply, socket}
    end
  end

  @impl true
  # D-99: the value goes to OpenBao and is kept in no assign: the form is emptied whatever happens.
  def handle_event("set_secret", params, %{assigns: %{environment: %{} = environment}} = socket),
    do: Tabs.guard_secret_event(socket, fn -> set_secret_event(params, environment, socket) end)

  def handle_event(
        "delete_secret",
        params,
        %{assigns: %{environment: %{} = environment}} = socket
      ) do
    %{current_scope: scope, application: application} = socket.assigns
    name = if is_binary(params["name"]), do: params["name"], else: ""

    socket =
      case Deployments.delete_secret(
             scope,
             application.name,
             {:environment, environment.name},
             name
           ) do
        {:ok, _secret} ->
          put_flash(
            socket,
            :info,
            "You deleted the secret #{name} in #{environment.name}, with all its versions."
          )

        {:error, reason} ->
          put_flash(
            socket,
            :error,
            secret_refusal(reason, name, application.name, {:environment, environment.name})
          )
      end

    {:noreply, read(socket, environment)}
  end

  def handle_event(action, _params, socket) when action in ["set_secret", "delete_secret"],
    do: {:noreply, socket}

  defp set_secret_event(params, environment, socket) do
    %{current_scope: scope, application: application} = socket.assigns
    given = if is_map(params["secret"]), do: params["secret"], else: %{}
    name = given["name"]
    place = {:environment, environment.name}

    case Tabs.set_secret(scope, application, place, name, given["value"]) do
      {:ok, set} ->
        {:noreply,
         socket
         |> assign(:secret_form, empty_secret_form())
         |> put_flash(:info, set_said(name, "in #{environment.name}", set))
         |> read(environment)
         |> back_to_list(environment)}

      # The form stays, with the reason under its field or in the flash, while the person may
      # still set there.
      {:error, reason} ->
        refusal = secret_refusal(reason, name, application.name, place)

        # The refusal first, so that a list no longer open says so in its place.
        shown? = socket.assigns.setting == :secret and socket.assigns.secrets_manage?

        socket =
          socket
          |> refused_secret_form(:secret_form, {reason, refusal}, given, shown?)
          |> read(environment)
          |> marked_if_redirected()

        if socket.assigns.setting == :secret and socket.assigns.secrets_manage?,
          do: {:noreply, socket},
          else: {:noreply, left_secret_form(socket, environment)}
    end
  end

  # #699: a secret's form left on a refusal goes back to the list's address, as when it is set.
  defp left_secret_form(%{assigns: %{setting: :secret}} = socket, environment),
    do: socket |> assign(:setting, nil) |> back_to_list(environment)

  defp left_secret_form(socket, _environment), do: assign(socket, :setting, nil)
end
