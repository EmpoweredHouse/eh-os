defmodule EhosWeb.APIBuild do
  @moduledoc """
  Turns a build into what EHOS's API gives of it (D-146): GitHub's token's fields under `source`,
  as a deployment's (D-129), apart from what the run or the person stated, which EHOS does not
  check. The builds API and a refusal at the count of ephemeral environments give it in this one
  shape.
  """

  alias Ehos.Builds.Build

  @doc "A build as the API gives it, with the email of the person who registered it, if loaded."
  @spec shown(Build.t()) :: map()
  def shown(%Build{} = build) do
    %{
      id: build.id,
      image: build.image,
      image_digest: build.image_digest,
      manifest_digest: build.manifest_digest,
      bundle_digest: build.bundle_digest,
      # D-175: the name of a utility service's OpenAPI file, which its own route gives, or null.
      openapi: build.openapi_path,
      # D-EI: the export a deployment of the build would carry.
      ei_export: ei_export(build),
      # GitHub's token's alone; what a person stated stays under `stated`.
      ref: build.ref,
      source: source(build),
      stated: build.stated,
      registered_at: build.registered_at,
      registered_by: registered_by(build)
    }
  end

  defp ei_export(build) do
    case Ehos.EiExport.export_state(build) do
      {:exported, _id} -> %{state: "exported", reasons: []}
      {:paused, reasons} -> %{state: "paused", reasons: reasons}
      :none -> %{state: "none", reasons: []}
    end
  end

  defp source(%Build{run_id: nil}), do: nil

  defp source(build) do
    %{
      kind: "github_run",
      repository_id: build.repository_id,
      repository: build.repository,
      ref: build.ref,
      commit: build.commit,
      event: build.event,
      workflow: build.workflow,
      run_id: build.run_id,
      run_attempt: build.run_attempt
    }
  end

  defp registered_by(%Build{registered_by_person: %{email: email}}), do: email
  defp registered_by(_build), do: nil
end
