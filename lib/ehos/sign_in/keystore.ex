defmodule Ehos.SignIn.Keystore do
  @moduledoc """
  attesto's keystore over EHOS's own keys (D-33), so the key that signs credentials is the only
  key, and ID tokens say `alg: "Ed25519"`, as credentials and the JWKS do (D-66).
  """

  @behaviour Attesto.Keystore

  alias Ehos.Credentials.Keys

  @alg "Ed25519"

  @impl true
  def signing_pem, do: Keys.to_pem(Keys.get().current)

  @impl true
  def verification_pems, do: Enum.map(Keys.get().all, &Keys.to_pem/1)

  @impl true
  def key_algs, do: Map.new(Keys.get().all, &{&1.kid, @alg})

  @impl true
  def signing_alg, do: @alg

  @impl true
  def verification_key_metadata, do: %{}
end
