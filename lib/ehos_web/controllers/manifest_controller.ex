defmodule EhosWeb.ManifestController do
  @moduledoc """
  `POST /api/v1/applications/manifests`: submits an application manifest, as the console's upload
  does (D-32). The body is the document; the caller is authenticated by `EhosWeb.Plugs.APIAuth`,
  and `Ehos.Applications.submit_manifest/2` authorizes, decides and records.

  | Status | When |
  | --- | --- |
  | 201 | A new version was recorded |
  | 200 | The application already had a version with this digest; nothing was created |
  | 403 | `forbidden`: the caller does not hold `ehos.application.register` where it is needed, or at no platform or application, whatever the document |
  | 413 | `too_large`: the body is larger than a manifest may be (`EhosWeb.Plugs.RawBody`) |
  | 422 | `invalid`: the document is refused; `reasons` names the fields: the first 50 reasons, sorted and each cut to 256 code points, then a line counting any more |
  | 429 | `too_many_calls`: the person sent more than 60 documents in a minute (`EhosWeb.DocumentChecks`) |

  A refusal answers `{"error", "message"}` (`docs/refusals.md`), with the Applications page's
  sentence (`EhosWeb.ApplicationsLive.refusal/1`).
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4, refuse: 5]

  alias Ehos.Applications
  alias EhosWeb.ApplicationsLive

  @doc "`POST /api/v1/applications/manifests`: submits an application manifest."
  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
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
        refuse(conn, :forbidden, :forbidden, ApplicationsLive.refusal(:forbidden))

      {:error, reasons} when is_list(reasons) ->
        refuse(conn, :unprocessable_entity, :invalid, "The manifest is refused.", %{
          reasons: reasons
        })
    end
  end
end
