defmodule Ehos.Licensing.InstallationKey do
  @moduledoc """
  The installation's own Ed25519 key pair (D-212, "The installation's identity"), one row, made at
  the governance plane's first start: `kid`, the public key's RFC 7638 thumbprint, which is the
  installation's identifier, and the private key as a JWK, which signs what the installation sends
  the license server.
  """

  use Ecto.Schema

  @type t :: %__MODULE__{}

  @primary_key {:id, :boolean, autogenerate: false}
  schema "licensing_installation_key" do
    field :kid, :string
    field :private_jwk, :map, redact: true
    field :inserted_at, :utc_datetime_usec, read_after_writes: true
  end
end
