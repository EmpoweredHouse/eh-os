defmodule EhosWeb.ApplicationLive.Builds do
  @moduledoc """
  What the tab Promotions of an application reads of its builds (`EhosWeb.PromotionsLive`, D-235):
  where each build runs (D-156), where the reader may deploy one, and which ephemeral environments
  they may remove.
  """

  use EhosWeb, :html

  alias Ehos.Authority
  alias Ehos.Deployments
  alias Ehos.Environments

  @doc """
  Where the reader may deploy a build of the page's application: its ephemeral environments among
  the page's tabs where they may deploy, or `[]` when they may make a new one; `:none` offers
  nothing.
  """
  @spec build_targets(Phoenix.LiveView.Socket.t()) :: [map()] | :none
  # Whether to offer deploying a build, which the deploy page decides: to one of the application's
  # own ephemeral environments where the person may deploy it, or to a new one they may make
  # (D-156); production is reached by promotion (D-105). `:none` offers nothing.
  def build_targets(%{assigns: %{current_scope: scope, application: application, tabs: tabs}}) do
    targets =
      Enum.filter(tabs, fn environment ->
        environment.type == :ephemeral and environment.application_id == application.id and
          Authority.allowed?(
            scope.person,
            "ehos.application.deploy",
            {:application, application.id, environment.id}
          )
      end)

    if targets == [] and not Environments.makes_ephemeral?(scope, application),
      do: :none,
      else: targets
  end

  @doc """
  Assigns `build_removable`, the names of the application's ephemeral environments the reader may
  remove, and `build_removable_of`, the ids of the page's tabs it was read for; unless the tabs are
  those it was last read for.
  """
  @spec build_removable(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  # #1221: the names of the application's ephemeral environments the reader may remove, as the
  # Environments page offers them.
  # #1222: who may remove which is asked again when the tabs change, or a removal fails, not each
  # time the Promotions tab opens or its filter changes; the removal itself is decided again anyway.
  def build_removable(%{assigns: %{tabs: tabs, build_removable_of: of}} = socket) do
    ids = Enum.map(tabs, & &1.id)

    if ids == of,
      do: socket,
      else: assign(socket, build_removable: removable_names(socket), build_removable_of: ids)
  end

  @doc """
  The id of the tab of that name, or of the event's `"name"`, that the Promotions tab offers Remove
  for, or `nil`.
  """
  @spec offered_id(Phoenix.LiveView.Socket.t(), String.t() | map() | nil) :: String.t() | nil
  def offered_id(socket, %{"name" => name}) when is_binary(name), do: offered_id(socket, name)

  def offered_id(%{assigns: %{tabs: tabs, build_removable: offered}}, name)
      when is_binary(name) do
    if name in offered, do: Enum.find_value(tabs, &(&1.name == name && &1.id))
  end

  def offered_id(_socket, _params), do: nil

  defp removable_names(%{assigns: %{current_scope: scope, application: application, tabs: tabs}}) do
    ephemeral = Enum.filter(tabs, &(&1.application_id == application.id))
    ids = EhosWeb.EnvironmentsLive.removable(scope, ephemeral)
    for environment <- ephemeral, environment.id in ids, into: MapSet.new(), do: environment.name
  end

  @doc """
  The application's ephemeral environments among the page's tabs, by the build that runs in each,
  as a map of a build's id to their names; from `in_force`, the deployments in force by
  environment as `Ehos.Deployments.in_force_by_environment/1` gives them, when the caller read
  them already.
  """
  @spec builds_running(Phoenix.LiveView.Socket.t(), %{Ecto.UUID.t() => map()} | nil) :: %{
          String.t() => [String.t()]
        }
  # D-156: the application's own ephemeral environments the page shows, by the build of the newest
  # deployment there that may be in force.
  def builds_running(socket, in_force \\ nil)

  def builds_running(%{assigns: %{application: application}} = socket, nil),
    do: builds_running(socket, Deployments.in_force_by_environment(application.id))

  def builds_running(%{assigns: %{application: application, tabs: tabs}}, in_force) do
    for environment <- tabs,
        environment.type == :ephemeral and environment.application_id == application.id,
        %{build_id: build_id} when is_binary(build_id) <- [in_force[environment.id]],
        reduce: %{} do
      running -> Map.update(running, build_id, [environment.name], &(&1 ++ [environment.name]))
    end
  end
end
