defmodule EhosWeb.SchemaController do
  @moduledoc """
  `GET /schemas/ehos.yaml/<version>.json`: the JSON Schema of a version of `ehos.yaml`, byte for
  byte as the release carries it in `priv/schemas/` (D-51). An editor, CI or a template validates
  a file against it without asking EHOS anything else.

  It is public, as the keys at `/.well-known/jwks.json` are: the format is no secret, and whoever
  validates a file may hold no credential. Any origin may read it, so a tool in a browser can too.
  """

  use EhosWeb, :controller

  alias Ehos.Applications.EhosYaml

  @doc false
  def show(conn, %{"file" => file}) do
    with ["v" <> _ = version, ""] <- String.split(file, ".json", parts: 2),
         {:ok, document} <- EhosYaml.schema_document("ehos.yaml/" <> version) do
      conn
      |> put_resp_content_type("application/schema+json")
      |> put_resp_header("access-control-allow-origin", "*")
      # A released version never changes, but an installation may run one not yet released.
      |> put_resp_header("cache-control", "public, max-age=3600")
      |> send_resp(200, document)
    else
      _unknown ->
        conn
        |> put_status(:not_found)
        |> json(%{
          errors: %{
            detail: "no such schema; EHOS accepts #{Enum.join(EhosYaml.versions(), ", ")}"
          }
        })
    end
  end
end
