defmodule Ehos.SoftAuthenticator do
  @moduledoc """
  A passkey in a test (D-257): an authenticator in software, with an ES256 key of its own, that
  answers the options EHOS gives as a browser and a device would, in the form that
  `assets/js/passkey.js` sends. `verified: false` makes one that does not verify its user. Each
  is new, so its credential id is unique, as the database requires. The tests of `wax_`'s part
  run on recorded answers instead, in `test/support/fixtures/passkeys/`.
  """

  @enforce_keys [:credential_id, :private_key, :public_key]
  defstruct [
    :credential_id,
    :private_key,
    :public_key,
    :user_handle,
    :extensions,
    sign_count: 0,
    verified: true
  ]

  @type t :: %__MODULE__{}

  @doc """
  A new authenticator; `verified: false` for one that does not verify its user, and `extensions:`
  for the CBOR bytes it puts after its sign-ins' data, with the flag ED.
  """
  @spec new(keyword()) :: t()
  def new(opts \\ []) do
    {public, private} = :crypto.generate_key(:ecdh, :secp256r1)

    %__MODULE__{
      credential_id: :crypto.strong_rand_bytes(32),
      private_key: private,
      public_key: public,
      sign_count: Keyword.get(opts, :sign_count, 0),
      verified: Keyword.get(opts, :verified, true),
      extensions: Keyword.get(opts, :extensions)
    }
  end

  @doc """
  Makes a passkey for `options`, the options of a registration that EHOS gave, at `origin`. It
  answers the authenticator, which keeps the person's handle, and what the browser sends.
  """
  @spec register(t(), map(), String.t()) :: {t(), map()}
  def register(%__MODULE__{} = authenticator, options, origin) do
    rp_id = get_in(options, ["rp", "id"])
    user_handle = options |> get_in(["user", "id"]) |> decode()

    <<4, x::binary-size(32), y::binary-size(32)>> = authenticator.public_key

    cose_key =
      CBOR.encode(%{1 => 2, 3 => -7, -1 => 1, -2 => bytes(x), -3 => bytes(y)})

    attested =
      <<0::128, byte_size(authenticator.credential_id)::16, authenticator.credential_id::binary,
        cose_key::binary>>

    auth_data = auth_data(authenticator, rp_id, 0x40) <> attested

    attestation =
      CBOR.encode(%{"fmt" => "none", "attStmt" => %{}, "authData" => bytes(auth_data)})

    client_data = client_data("webauthn.create", options["challenge"], origin)

    {%{authenticator | user_handle: user_handle},
     %{
       "attestation_object" => encode(attestation),
       "client_data_json" => encode(client_data),
       "transports" => ["internal"]
     }}
  end

  @doc """
  Uses the passkey for `options`, the options of a sign-in that EHOS gave, at `origin`. Each use
  counts one more signature, unless the authenticator was made with a count of 0 that it keeps.
  """
  @spec assert(t(), map(), String.t()) :: {t(), map()}
  def assert(%__MODULE__{} = authenticator, options, origin) do
    authenticator = counted(authenticator)
    auth_data = signed_in_data(authenticator, options["rpId"])
    client_data = client_data("webauthn.get", options["challenge"], origin)
    message = auth_data <> :crypto.hash(:sha256, client_data)
    signature = :crypto.sign(:ecdsa, :sha256, message, [authenticator.private_key, :secp256r1])

    {authenticator,
     %{
       "id" => encode(authenticator.credential_id),
       "authenticator_data" => encode(auth_data),
       "client_data_json" => encode(client_data),
       "signature" => encode(signature),
       "user_handle" => authenticator.user_handle && encode(authenticator.user_handle)
     }}
  end

  defp signed_in_data(%__MODULE__{extensions: nil} = authenticator, rp_id),
    do: auth_data(authenticator, rp_id, 0)

  defp signed_in_data(authenticator, rp_id),
    do: auth_data(authenticator, rp_id, 0x80) <> authenticator.extensions

  defp counted(%__MODULE__{sign_count: 0} = authenticator), do: authenticator
  defp counted(authenticator), do: %{authenticator | sign_count: authenticator.sign_count + 1}

  # User present always; user verified when the authenticator verifies; `extra` for the bit of
  # attested data.
  defp auth_data(authenticator, rp_id, extra) do
    flags = Bitwise.bor(0x01, extra) |> Bitwise.bor(if authenticator.verified, do: 0x04, else: 0)
    :crypto.hash(:sha256, rp_id) <> <<flags, authenticator.sign_count::32>>
  end

  defp client_data(type, challenge, origin),
    do:
      JSON.encode!(%{
        "type" => type,
        "challenge" => challenge,
        "origin" => origin,
        "crossOrigin" => false
      })

  defp bytes(value), do: %CBOR.Tag{tag: :bytes, value: value}
  defp encode(value), do: Base.url_encode64(value, padding: false)
  defp decode(value), do: Base.url_decode64!(value, padding: false)
end
