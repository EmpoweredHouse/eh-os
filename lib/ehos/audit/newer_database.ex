defmodule Ehos.Audit.NewerDatabase do
  @moduledoc """
  Raised when a pod is asked to decide while the database holds a migration its release does not
  ship (`Ehos.Repo.Migrations.newer?/0`).

  While EHOS is upgraded, a pod of the release before still serves after a pod of the new release
  has migrated the database. It can no longer say what a decision means, so it answers 503 with
  this message, as `Ehos.Applications.Manifest.NewerVersion` answers a manifest it cannot read,
  until the rollout ends and the new release answers instead. Nothing was changed.
  """

  defexception plug_status: 503

  @doc "What a program matches on: the code of `docs/refusals.md`."
  @spec code() :: String.t()
  def code, do: "upgrade_in_progress"

  @impl true
  def message(%__MODULE__{}) do
    "An upgrade of EHOS is in progress, and the server that answered still runs the earlier " <>
      "version, so it makes no change. Try again when the upgrade has finished."
  end
end
