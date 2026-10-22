defmodule Ehos.Applications.Manifest.NewerVersion do
  @moduledoc """
  Raised when a stored manifest names a version newer than this EHOS reads (#895).

  While EHOS is upgraded, a pod of the release before can read a manifest a pod of the new one
  stored. It cannot say what that manifest grants, so it answers 503 with this message rather than
  failing as an error, until the rollout ends and the new release answers instead.
  """

  alias Ehos.Applications.Manifest

  defexception [:schema, plug_status: 503]

  @impl true
  def message(%__MODULE__{schema: schema}) do
    newest = List.last(Manifest.versions())

    "the manifest is an #{schema}, newer than this EHOS, which reads up to #{newest}: EHOS is " <>
      "being upgraded, so try again once the upgrade has finished"
  end
end
