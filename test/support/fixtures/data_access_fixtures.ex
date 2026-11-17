defmodule Ehos.DataAccessFixtures do
  @moduledoc """
  A session's key for tests, as `ehosctl` makes one (D-179): an ECDSA P-256 key pair, its public
  half as its `SubjectPublicKeyInfo` in base64, and the SHA-256 of that, which a data gateway
  sends the governance plane.
  """

  @doc "A new key: `public_key` as a session is opened with it, and its `fingerprint` in base64."
  @spec session_key() :: %{public_key: String.t(), fingerprint: String.t()}
  def session_key do
    {:ECPrivateKey, _version, _private, params, point, _attributes} =
      :public_key.generate_key({:namedCurve, :secp256r1})

    {:SubjectPublicKeyInfo, der, :not_encrypted} =
      :public_key.pem_entry_encode(:SubjectPublicKeyInfo, {{:ECPoint, point}, params})

    %{public_key: Base.encode64(der), fingerprint: Base.encode64(:crypto.hash(:sha256, der))}
  end
end
