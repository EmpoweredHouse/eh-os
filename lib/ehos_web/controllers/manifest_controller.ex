defmodule EhosWeb.ManifestController do
  @moduledoc """
  `POST /api/applications/manifests`: submits an application manifest, as the console's upload
  does (D-32). The body is the document; the caller is authenticated by `EhosWeb.Plugs.APIAuth`,
  and `Ehos.Applications.submit_manifest/2` authorizes, decides and records.

  | Status | When |
  | --- | --- |
  | 201 | A new version was recorded |
  | 200 | The application already had a version with this digest; nothing was created |
  | 403 | The caller does not hold `ehos.application.register` where it is needed, or at no platform or application, whatever the document (D-50) |
  | 413 | The body is larger than a manifest may be (`EhosWeb.Plugs.RawBody`) |
  | 422 | The document is refused; `errors.reasons` names the fields: the first 50 reasons, sorted and each cut to 256 code points, then a line counting any more |
  """

  use EhosWeb, :controller

  alias Ehos.Applications

  @doc false
  def create(conn, _params) do
    case Applications.submit_manifest(conn.assigns.current_scope, conn.private.ehos_raw_body) do
      {:ok, version, outcome} ->
        conn
        |> put_status(if(outcome == :created, do: :created, else: :ok))
        |> json(%{
          application: version.application.name,
          version: version.id,
          digest: version.digest,
          outcome: outcome
        })

      {:error, :forbidden} ->
        conn
        |> put_status(:forbidden)
        |> json(%{
          errors: %{detail: "this needs ehos.application.register, which you do not hold"}
        })

      {:error, reasons} when is_list(reasons) ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{errors: %{detail: "the manifest is refused", reasons: reasons}})
    end
  end
end
