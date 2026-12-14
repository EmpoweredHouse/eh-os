defmodule EhosWeb.ApplicationLive.Tabs do
  @moduledoc """
  What the LiveViews of an application's tabs share (D-230): the assigns of the frame, the
  environments the reader may see, the moves of deployments they listen to, the way to the
  Overview, and the guard of a form that carries a secret's value (D-99).
  """

  use EhosWeb, :verified_routes

  import Phoenix.Component, only: [assign: 3]
  import Phoenix.LiveView, only: [connected?: 1, push_navigate: 2, push_patch: 2, put_flash: 3]

  alias Ehos.Builds
  alias Ehos.Deployments
  alias Ehos.Secrets
  alias EhosWeb.Authorize

  @form_failed "The form failed after you sent it, so the page can show an old list. " <>
                 "Check the list before you set the value again."

  @doc """
  Assigns what the frame asks of every tab: `builds?`, whether the reader may read the builds;
  `by_hand?`, whether they may deploy an image by hand; and `previews?`, whether the Previews tab
  is theirs, as `EhosWeb.ObjectHooks` answered it.
  """
  @spec assign_frame(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def assign_frame(socket) do
    %{current_scope: scope, application: application, object: object} = socket.assigns
    {held, socket} = Authorize.held(socket)

    socket
    |> assign(:builds?, Builds.readable?(scope, application))
    # The deployment of an image by hand is a page of its own, linked for whoever it lets in for
    # this application, as the tabs link it.
    |> assign(:by_hand?, within?(held, EhosWeb.DeployLive, application))
    # #2375: what the Previews tab is made of is read when the tab is shown.
    |> assign(:previews?, Enum.any?(object.tabs, &(&1.id == "previews")))
  end

  @doc """
  Whether `held` lets its holder into `page`, a LiveView that opens to whoever holds its
  capability anywhere, within `application`.
  """
  @spec within?(Ehos.Authority.held(), module(), Ehos.Applications.Application.t()) :: boolean()
  def within?(held, page, application) do
    {capability, :anywhere} = page.__authorize__()
    Authorize.permits?(held, {capability, :within_application}, application)
  end

  @doc """
  Assigns `tabs`, the environments of the application the reader may see: production first, apart
  from the ephemeral environments, each group by name. The components of the tabs read them under
  that name.
  """
  @spec assign_environments(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  # #1208: production first, apart from the ephemeral environments; each group by name.
  def assign_environments(%{assigns: %{current_scope: scope, application: application}} = socket) do
    environments =
      scope
      |> Deployments.visible_environments(application)
      |> Enum.sort_by(&{&1.type != :production, &1.name})

    assign(socket, :tabs, environments)
  end

  @doc """
  Listens, once the page is connected, to each move of a deployment on `topics`, as
  `Ehos.Deployments.subscribe/1` names them.
  """
  @spec listen(Phoenix.LiveView.Socket.t(), [{:application | :environment, Ecto.UUID.t()}]) ::
          Phoenix.LiveView.Socket.t()
  # D-65, and D-70: every move is sent on the topics of its application and of its environment.
  def listen(socket, topics) do
    if connected?(socket), do: Enum.each(topics, &(:ok = Deployments.subscribe(&1)))
    socket
  end

  @doc """
  Whether `deployment` moved in an environment of `tabs`, which the reader may see: a page that
  shows only those reads nothing again for a move elsewhere.
  """
  @spec seen?(Phoenix.LiveView.Socket.t(), Ehos.Deployments.Deployment.t()) :: boolean()
  def seen?(%{assigns: %{tabs: environments}}, %{environment_id: id}),
    do: Enum.any?(environments, &(&1.id == id))

  @doc """
  Each environment the reader may see, with the deployment in force there: from `in_force`, as
  `Ehos.Deployments.in_force_by_environment/1` gives them, when the caller read them already.
  """
  @spec places(Phoenix.LiveView.Socket.t(), %{Ecto.UUID.t() => map()} | nil) :: [map()]
  def places(socket, in_force \\ nil)

  def places(%{assigns: %{application: application}} = socket, nil),
    do: places(socket, Deployments.in_force_by_environment(application.id))

  def places(%{assigns: %{tabs: environments}}, in_force),
    do:
      for(
        environment <- environments,
        do: %{environment: environment, deployment: in_force[environment.id]}
      )

  @doc "Sends the reader to the application's Overview, a LiveView of its own."
  @spec to_overview(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def to_overview(%{assigns: %{application: application}} = socket),
    do: push_navigate(socket, to: ~p"/applications/#{application.name}")

  @doc """
  Patches the tab to `to`, an address of the same LiveView, unless the socket already leads
  elsewhere.
  """
  @spec back_to(Phoenix.LiveView.Socket.t(), String.t()) :: Phoenix.LiveView.Socket.t()
  def back_to(%{redirected: nil} = socket, to), do: push_patch(socket, to: to)
  def back_to(socket, _to), do: socket

  @doc """
  The environment `environment` removed from the reader's sight since the page opened: said, and
  the reader sent to the Overview.
  """
  @spec no_longer_visible(Phoenix.LiveView.Socket.t(), map()) :: Phoenix.LiveView.Socket.t()
  def no_longer_visible(%{assigns: %{application: application}} = socket, environment) do
    socket
    |> put_flash(:error, "You can no longer see #{application.name} in #{environment.name}.")
    |> to_overview()
  end

  @doc """
  Sets the secret `name` of `application` at `where` to `value`, as
  `Ehos.Deployments.set_secret_guarded/5` does.
  """
  @spec set_secret(Ehos.Accounts.Scope.t(), map(), tuple(), term(), term()) ::
          {:ok, map()} | {:error, term()}
  # A crash here would put the event, value and all, in the process's crash report: an exception,
  # an exit (a pool's checkout that timed out) or a throw is told as the store's failure, and its
  # kind alone is logged.
  def set_secret(scope, application, where, name, value),
    do: Deployments.set_secret_guarded(scope, application.name, where, name, value)

  @doc """
  Runs `handle`, a handler of a form that carries a secret's value, and tells a crash in it as the
  form's failure, with the socket it had, so that no crash report holds the value.
  """
  @spec guard_secret_event(Phoenix.LiveView.Socket.t(), (-> {:noreply,
                                                             Phoenix.LiveView.Socket.t()})) ::
          {:noreply, Phoenix.LiveView.Socket.t()}
  # #506: a form that carries a secret's value is handled whole inside this guard. A crash in the
  # handler after the setting, gathering the tab again say, would end the LiveView with the event,
  # value and all, as its crash report's last message. Here it is logged by its kind and where it
  # was, and the view goes on with the socket it had, which rendered before and holds no value,
  # told to look before setting the value again. A crash rendering the new state comes after the
  # handler has returned, and is not covered: a template's bug, not a setting's.
  def guard_secret_event(socket, handle) do
    handle.()
  rescue
    # #1593: refused before anything was set; the page says why rather than crashing on it.
    refused in Ehos.Audit.NewerDatabase ->
      {:noreply, put_flash(socket, :error, Exception.message(refused))}

    exception ->
      Secrets.log_crash("A secret's form failed", exception, __STACKTRACE__)
      {:noreply, put_flash(socket, :error, @form_failed)}
  catch
    kind, _reason ->
      Secrets.log_crash("A secret's form failed", kind, __STACKTRACE__)
      {:noreply, put_flash(socket, :error, @form_failed)}
  end
end
