defmodule Ehos.Ei.OpenApi do
  @moduledoc """
  The OpenAPI 3.1 document of the `ei` role's `v1`, which the role serves at `/openapi.json` to
  anyone, and which its tests hold its answers to (`Ehos.Ei.OpenApiTest`). It is
  `priv/openapi/ehos.ei/v1.json`, read when the role is compiled, so a release serves the document
  it was built with.
  """

  @path Path.expand("../../../priv/openapi/ehos.ei/v1.json", __DIR__)
  @external_resource @path
  @document File.read!(@path)
  # A document that is not JSON stops the build, not the first reader.
  Jason.decode!(@document)

  @doc "The document, as served."
  @spec document() :: String.t()
  def document, do: @document
end
