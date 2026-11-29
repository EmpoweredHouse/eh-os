defmodule EhosWeb.UpgradeInProgress do
  @moduledoc """
  Tells a person on a console page why their action did nothing while an upgrade rolls out.

  A decision a pod of the release before refuses raises `Ehos.Audit.NewerDatabase` inside the
  page's process, which the page's client mounts again. Mounted again, and only then, the page asks
  whether the upgrade is in progress, and says so in the flash. A page's first mount asks nothing,
  so it costs no query. Every LiveView runs it (`EhosWeb.live_view/0`).
  """

  import Phoenix.LiveView, only: [connected?: 1, get_connect_params: 1, put_flash: 3]

  alias Ehos.Audit

  @doc "Puts the refusal in the flash of a page mounted again while an upgrade is in progress."
  @spec on_mount(:default, map() | :not_mounted_at_router, map(), Phoenix.LiveView.Socket.t()) ::
          {:cont, Phoenix.LiveView.Socket.t()}
  def on_mount(:default, _params, _session, socket) do
    if mounted_again?(socket) and Audit.upgrade_in_progress?(),
      do: {:cont, put_flash(socket, :error, Exception.message(%Audit.NewerDatabase{}))},
      else: {:cont, socket}
  end

  # LiveView's client counts its mounts of a page in `_mounts`: 0 the first time. Only a page
  # mounted at the router has connect params; a nested LiveView raises on asking for them.
  defp mounted_again?(%{parent_pid: nil} = socket),
    do: connected?(socket) and Map.get(get_connect_params(socket) || %{}, "_mounts", 0) > 0

  defp mounted_again?(_nested), do: false
end
