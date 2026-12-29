defmodule EhosWeb.EhosYamlController do
  @moduledoc """
  `POST /api/v1/ehos-yaml/check`: checks an `ehos.yaml`, or an application manifest, as the
  console's checking page does, and records nothing (D-51). CI and `ehosctl verify` call it. The
  body is the document; any valid credential for EHOS's API may call it (`EhosWeb.Plugs.APIAuth`),
  because it decides nothing.

  | Status | When |
  | --- | --- |
  | 200 | The document is valid. For `ehos.yaml`, `document` is what EHOS reads, defaults applied, and `manifest_adds` the keys the generator adds; for a manifest, what EHOS would act on: its kind, its two digests, its roles and, for a v2, `runtime`, what EHOS reads from its `needs`, `serves`, `health` and, from `ehos.yaml/v2`, `sign_in` |
  | 401 | No valid credential for EHOS's API |
  | 413 | The body is larger than a manifest may be (`EhosWeb.Plugs.RawBody`) |
  | 422 | The document is refused; each of `errors` has the `path` of the value it is about, its `line` when known, and a `message` |
  | 429 | `too_many_calls`: the person sent more than 60 documents in a minute (`EhosWeb.DocumentChecks`) |
  """

  use EhosWeb, :controller

  alias Ehos.Applications
  alias Ehos.Applications.EhosYaml

  @doc """
  `POST /api/v1/ehos-yaml/check`: checks an `ehos.yaml` and answers what EHOS says of it.
  """
  @spec check(Plug.Conn.t(), map()) :: Plug.Conn.t()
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
        runtime = manifest.runtime && runtime(manifest.runtime)
        json(conn, %{manifest | runtime: runtime} |> Map.put(:valid, true))

      {:error, errors} ->
        conn
        |> put_status(:unprocessable_entity)
        |> json(%{valid: false, errors: errors})
    end
  end

  # What EHOS reads from an ehos.manifest/v2's ehos.yaml keys, defaults applied, and the version of
  # ehos.yaml they are read as: each key of that version's schema but `schema` and `application`,
  # which the manifest has of its own, and nothing the model has beyond them.
  defp runtime(model) do
    model
    |> EhosYaml.to_map()
    |> Map.take(EhosYaml.keys(model.version) -- ~w(schema application))
    |> Map.put("ehos_yaml", model.version)
  end
end
