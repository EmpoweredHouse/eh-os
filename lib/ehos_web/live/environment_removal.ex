defmodule EhosWeb.EnvironmentRemoval do
  @moduledoc """
  The typed removal of an ephemeral environment from a list (D-156, #1210), as the Environments
  list, the deploy page at the count and an application's Builds tab offer it: **Remove** opens
  the confirmation under the list, **Cancel** closes it, and the removal is decided by its name, as
  on the environment's own page (D-100). Each page says what it offers; what follows a removal is
  the page's own.

  A page keeps three assigns: `removing`, the name whose confirmation is open, `removing_id`, the
  id of the environment the page showed under that name, and `removal_refused`, a wrong name typed
  for it, said under its field. A name is free again once its environment is removed, so a removal
  removes the environment the page showed, never another made since under its name (#1255).
  """

  import Phoenix.Component, only: [assign: 2]

  alias Ehos.Environments
  alias Ehos.Environments.Environment
  alias EhosWeb.EnvironmentsLive

  @typedoc "What a removal came to, for the page to show."
  @type outcome ::
          {:removed, Environment.t()}
          | {:confirm, String.t(), String.t()}
          | {:refused, String.t()}

  @doc """
  Opens the confirmation for `name` when the page offers Remove for the environment `shown`, the
  id of the one it showed under that name, and closes any open one when `shown` is nil. A refusal
  said under the field before is not said under a new one.
  """
  @spec choose(Phoenix.LiveView.Socket.t(), String.t(), Ecto.UUID.t() | nil) ::
          Phoenix.LiveView.Socket.t()
  def choose(socket, name, shown),
    do: assign(socket, removing: shown && name, removing_id: shown, removal_refused: nil)

  @doc "Closes the confirmation, and what was said under its field."
  @spec cancel(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def cancel(socket), do: assign(socket, removing: nil, removing_id: nil, removal_refused: nil)

  @doc """
  The id of the environment whose confirmation is open, when `params` name it; nil for a removal
  no confirmation opened, as only a crafted event sends.
  """
  @spec shown(Phoenix.LiveView.Socket.t(), term()) :: Ecto.UUID.t() | nil
  def shown(%{assigns: %{removing: name, removing_id: id}}, %{"name" => name})
      when is_binary(name),
      do: id

  def shown(_socket, _params), do: nil

  @doc """
  Removes the environment `params` name, once its name is typed, for `scope`, as its own page
  decides it. A wrong name typed for one the page `offered?` is said under its field; any other
  refusal, a wrong name for one the page did not offer included, as only a crafted event sends
  it, is for the flash. An ephemeral environment of no application that `scope` may remove is
  removed on its own page alone, which says whose deployments go with it (D-133). `shown` is the
  id of the environment the page showed under that name: another of that name made since is
  refused as one that no longer exists, and so is any removal with none, which no confirmation
  the page opened sends (#1255).
  """
  @spec remove(
          Ehos.Accounts.Scope.t(),
          map(),
          (Environment.t() -> boolean()),
          Ecto.UUID.t() | nil
        ) :: outcome()
  def remove(scope, params, offered?, shown) do
    case own_page_only(scope, params) do
      %Environment{name: name} ->
        {:refused, "Remove #{name} on its own page, which says whose deployments go with it."}

      nil ->
        removed(scope, params, offered?, shown)
    end
  end

  defp removed(_scope, _params, _offered?, nil),
    do: {:refused, EnvironmentsLive.refusal(:not_found)}

  defp removed(scope, params, offered?, shown),
    do: scope |> EnvironmentsLive.remove_named(params, shown) |> outcome(offered?)

  # Whoever may remove one of no application holds ehos.environment.manage on the platform (D-133);
  # for anyone else the name is not looked up at all, so neither the answer nor its time says
  # whether such an environment exists.
  defp own_page_only(scope, %{"name" => name}) when is_binary(name) do
    if Environments.manage?(scope), do: of_no_application(name)
  end

  defp own_page_only(_scope, _params), do: nil

  defp of_no_application(name) do
    case Environments.get_environment_by_name(name) do
      %Environment{type: :ephemeral, application_id: nil} = environment -> environment
      _other -> nil
    end
  end

  defp outcome({:ok, removed}, _offered?), do: {:removed, removed}

  defp outcome({:error, {:confirm, environment, said}}, offered?) do
    if offered?.(environment),
      do: {:confirm, environment.name, said},
      else: {:refused, said}
  end

  defp outcome({:error, said}, _offered?), do: {:refused, said}
end
