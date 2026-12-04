defmodule Ehos.Mcp.Keystore do
  @moduledoc """
  The `mcp` role's keystore for attesto: it holds no key (D-214). attesto's resource server needs
  one in its configuration, and the role never uses it: it verifies assistant tokens through EHOS
  (`Ehos.Mcp.Access.verify/4`) and signs nothing.
  """

  @behaviour Attesto.Keystore

  @impl true
  def verification_pems, do: []

  @impl true
  def signing_pem, do: raise("the mcp role signs nothing")

  @impl true
  def key_algs, do: %{}

  @impl true
  def signing_alg, do: "EdDSA"

  @impl true
  def verification_key_metadata, do: %{}
end
