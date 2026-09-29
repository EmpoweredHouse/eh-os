defmodule EhosWeb.EhosYamlController do
  @moduledoc """
  `POST /api/ehos-yaml/check`: checks an `ehos.yaml`, or an application manifest, as the console's
  checking page does, and records nothing (D-51). CI calls it, and `ehosctl` will. The body is the
  document; any valid credential for EHOS's API may call it (`EhosWeb.Plugs.APIAuth`), because it
  decides nothing.

  | Status | When |
  | --- | --- |
  | 200 | The document is valid. For `ehos.yaml`, `document` is what EHOS reads, defaults applied, and `manifest_adds` the keys the generator adds; for a manifest, what EHOS would act on |
  | 401 | No valid credential for EHOS's API |
  | 413 | The body is larger than a manifest may be (`EhosWeb.Plugs.RawBody`) |
  | 422 | The document is refused; each of `errors` has the `path` of the value it is about, its `line` when known, and a `message` |
  """

  use EhosWeb, :controller

  alias Ehos.Applications
  alias Ehos.Applications.EhosYaml

  @doc false
  def check(conn, _params) do
    case Applications.check_document(conn.private.ehos_raw_body) do
      {:ok, {:ehos_yaml, model}} ->
        json(conn, %{
          valid: true,
          version: model.version,
          latest: EhosYaml.latest(),
          document: EhosYaml.to_map(model),
          manifest_adds:
            for(
              {key, source} <- EhosYaml.manifest_additions(model),
              do: %{key: key, source: source}
            )
        })

      {:ok, {:manifest, manifest}} ->
        json(conn, Map.put(manifest, :valid, true))

      {:error, errors} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{valid: false, errors: errors})
    end
  end
end
