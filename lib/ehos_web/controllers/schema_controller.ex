defmodule EhosWeb.SchemaController do
  @moduledoc """
  Serves `GET /schemas/ehos.yaml/<version>.json`, the JSON Schema of a version of `ehos.yaml`, byte for
  byte as the release carries it in `priv/schemas/` (D-51). An editor, CI or a template validates
  a file against it without asking EHOS anything else.

  `GET /schemas/ehos.bundle/<version>.json` is the JSON Schema of a bundle's index, `bundle.json`,
  the same way (D-146), for `mix eh_os_contract.bundle` and anyone who checks one.

  It is public, as the keys at `/.well-known/jwks.json` are: the format is no secret, and whoever
  validates a file may hold no credential. Any origin may read it, so a tool in a browser can too.
  """

  use EhosWeb, :controller

  alias Ehos.Applications.EhosYaml
  alias Ehos.Bundle

  @doc "`GET /schemas/ehos.yaml/:file`: one JSON Schema of `ehos.yaml`."
  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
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

  @doc "`GET /schemas/ehos.bundle/:file`: one JSON Schema of a build's bundle."
  @spec bundle(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def bundle(conn, %{"file" => file}) do
    with ["v" <> _ = version, ""] <- String.split(file, ".json", parts: 2),
         {:ok, document} <- Bundle.schema_document("ehos.bundle/" <> version) do
      conn
      |> put_resp_content_type("application/schema+json")
      |> put_resp_header("access-control-allow-origin", "*")
      |> put_resp_header("cache-control", "public, max-age=3600")
      |> send_resp(200, document)
    else
      _unknown ->
        conn
        |> put_status(:not_found)
        |> json(%{
          errors: %{detail: "no such schema; EHOS reads #{Enum.join(Bundle.versions(), ", ")}"}
        })
    end
  end
end
