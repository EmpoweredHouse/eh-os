defmodule EhosWeb.EnvironmentRemoval do
  @moduledoc """
  The typed removal of an ephemeral environment from a list (D-156, #1210), as the Environments
  list, the deploy page at the count and an application's Builds tab offer it: **Remove** opens
  the confirmation under the list, **Cancel** closes it, and the removal is decided by its name, as
  on the environment's own page (D-100). Each page says what it offers; what follows a removal is
  the page's own.

  A page keeps two assigns: `removing`, the name whose confirmation is open, and
  `removal_refused`, a wrong name typed for it, said under its field.
  """

  import Phoenix.Component, only: [assign: 2]

  alias Ehos.Environments.Environment
  alias EhosWeb.EnvironmentsLive

  @typedoc "What a removal came to, for the page to show."
  @type outcome ::
          {:removed, Environment.t()}
          | {:confirm, String.t(), String.t()}
          | {:refused, String.t()}

  @doc """
  Opens the confirmation for `name` when the page `offered?` its Remove, and closes any open one
  otherwise. A refusal said under the field before is not said under a new one.
  """
  @spec choose(Phoenix.LiveView.Socket.t(), String.t(), boolean()) :: Phoenix.LiveView.Socket.t()
  def choose(socket, name, offered?),
    do: assign(socket, removing: if(offered?, do: name), removal_refused: nil)

  @doc "Closes the confirmation, and what was said under its field."
  @spec cancel(Phoenix.LiveView.Socket.t()) :: Phoenix.LiveView.Socket.t()
  def cancel(socket), do: assign(socket, removing: nil, removal_refused: nil)

  @doc """
  Removes the environment `params` name, once its name is typed, for `scope`, as its own page
  decides it. A wrong name typed for one the page `offered?` is said under its field; any other
  refusal, a wrong name for one the page did not offer included, as only a crafted event sends
  it, is for the flash.
  """
  @spec remove(Ehos.Accounts.Scope.t(), map(), (Environment.t() -> boolean())) :: outcome()
  def remove(scope, params, offered?) do
    case EnvironmentsLive.remove_named(scope, params) do
      {:ok, removed} ->
        {:removed, removed}

      {:error, {:confirm, environment, said}} ->
        if offered?.(environment),
          do: {:confirm, environment.name, said},
          else: {:refused, said}

      {:error, said} ->
        {:refused, said}
    end
  end
end
