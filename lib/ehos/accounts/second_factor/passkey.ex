defmodule Ehos.Accounts.SecondFactor.Passkey do
  @moduledoc """
  The WebAuthn part of a passkey (D-257): the options a browser needs to make one or to use one,
  and the check of its answer with `wax_`. A passkey is made and used with user verification
  required, so the device asks for a fingerprint, a face or a PIN, and it is bound to the
  console's address, which `relying_party` names.

  The challenge of a registration stays with the caller, which keeps it on the server. The
  challenge of a sign-in also goes to the caller, which gives it to the browser signed, and gives
  it back with the answer once it has checked that EHOS made it in the last
  5 minutes. A challenge is kept only once a passkey's signature
  answers it, so it is accepted once, on any node, and what anyone can ask for writes nothing.
  Values that come from the browser are base64url, as `assets/js/passkey.js` sends them.
  """

  import Ecto.Query

  alias Ehos.Accounts.SecondFactor.{Factor, PasskeyChallenge}
  alias Ehos.Repo

  # ES256 first, which every platform authenticator offers, then RS256 for Windows Hello.
  @algorithms [-7, -257]
  @challenge_seconds 5 * 60
  @timeout_ms 2 * 60 * 1000

  @typedoc """
  The console as a relying party: its host (`id`), its origin, as a browser sends it, and the
  name an authenticator shows.
  """
  @type relying_party :: %{id: String.t(), origin: String.t(), name: String.t()}

  @typedoc "What `assets/js/passkey.js` sends of a new passkey, base64url."
  @type registration :: %{optional(String.t()) => term()}

  @typedoc "What `assets/js/passkey.js` sends of a passkey used, base64url."
  @type assertion :: %{optional(String.t()) => term()}

  @typedoc "A new passkey's data, checked, for `Factor.passkey_changeset/3`."
  @type credential :: %{
          credential_id: binary(),
          public_key: map(),
          sign_count: non_neg_integer(),
          aaguid: binary() | nil,
          transports: [String.t()],
          user_handle: binary()
        }

  @doc "The time a challenge of a sign-in is accepted for, in seconds."
  @spec challenge_seconds() :: pos_integer()
  def challenge_seconds, do: @challenge_seconds

  @doc """
  The challenge and the options of a new passkey for the person whose user handle is
  `user_handle` and whose name is `name`, at `rp`. `exclude` holds the ids of the person's
  passkeys, which an authenticator then does not make again.
  """
  @spec registration(relying_party(), {binary(), String.t()}, [binary()]) ::
          {Wax.Challenge.t(), map()}
  def registration(rp, {user_handle, name}, exclude) do
    challenge =
      Wax.new_registration_challenge(
        origin: rp.origin,
        rp_id: rp.id,
        user_verification: "required",
        attestation: "none",
        trusted_attestation_types: [:none, :self, :basic, :uncertain, :attca, :anonca],
        verify_trust_root: false,
        allowed_cose_algs: @algorithms,
        timeout: div(@timeout_ms, 1000)
      )

    options = %{
      "challenge" => encode(challenge.bytes),
      "rp" => %{"id" => rp.id, "name" => rp.name},
      "user" => %{"id" => encode(user_handle), "name" => name, "displayName" => name},
      "pubKeyCredParams" => Enum.map(@algorithms, &%{"type" => "public-key", "alg" => &1}),
      "authenticatorSelection" => %{
        "residentKey" => "preferred",
        "userVerification" => "required"
      },
      "excludeCredentials" => Enum.map(exclude, &credential_descriptor/1),
      "attestation" => "none",
      "timeout" => @timeout_ms
    }

    {challenge, options}
  end

  @doc """
  Checks `registration`, the browser's answer to `challenge`, and answers the passkey's data, with
  `user_handle`. It refuses with `:invalid_passkey` for an answer that is not to `challenge`, that
  another address made, without user verification, or that does not decode as a browser writes it.
  """
  @spec registered(Wax.Challenge.t(), binary(), term()) ::
          {:ok, credential()} | {:error, :invalid_passkey}
  def registered(%Wax.Challenge{} = challenge, user_handle, %{} = registration) do
    with {:ok, attestation} <- decoded(registration["attestation_object"]),
         :ok <- attestation_object(attestation),
         {:ok, client_data} <- decoded(registration["client_data_json"]),
         :ok <- answers(client_data, "webauthn.create", challenge.bytes),
         {:ok, {auth_data, _attestation}} <- Wax.register(attestation, client_data, challenge) do
      data = auth_data.attested_credential_data

      {:ok,
       %{
         credential_id: data.credential_id,
         public_key: data.credential_public_key,
         sign_count: auth_data.sign_count,
         aaguid: data.aaguid,
         transports: transports(registration["transports"]),
         user_handle: user_handle
       }}
    else
      _refused -> {:error, :invalid_passkey}
    end
  end

  def registered(_challenge, _user_handle, _registration), do: {:error, :invalid_passkey}

  @doc """
  A new challenge and the options of a sign-in with a passkey at `rp`. `allowed` holds the ids of
  the passkeys the browser may use; empty, the browser offers the passkeys it holds for the
  console's address. It keeps nothing: the caller keeps the challenge for `used/3`.
  """
  @spec sign_in_options(relying_party(), [binary()]) :: {binary(), map()}
  def sign_in_options(rp, allowed) do
    bytes = :crypto.strong_rand_bytes(32)

    {bytes,
     %{
       "challenge" => encode(bytes),
       "rpId" => rp.id,
       "allowCredentials" => Enum.map(allowed, &credential_descriptor/1),
       "userVerification" => "required",
       "timeout" => @timeout_ms
     }}
  end

  @doc """
  The passkey that `assertion` names, among `factors`, once `assertion` answers its `:challenge` at
  `rp`, with user verification, under the passkey's key. The caller puts the challenge there, once
  it has checked that `sign_in_options/2` made it in the last #{div(@challenge_seconds, 60)}
  minutes; `EhosWeb.Passkeys` is the only caller that does, and another caller must check the same.
  A challenge that a passkey answered is kept until then, and a second answer to it is refused, on
  any node. It moves the passkey's signature count
  forward, and refuses one that does not grow, unless the authenticator counts nothing, as a
  passkey that syncs between devices does.

  It refuses with `:unknown_passkey` for a passkey none of `factors` is, which the caller may
  record apart, and with `:invalid_passkey` for an answer that names no passkey. A refusal of a
  passkey it found, such as a copy whose count did not grow, names the passkey's person, whom the
  caller may record as the subject: `{:invalid_passkey, person_id}`.
  """
  @spec used(relying_party(), term(), (binary() -> Factor.t() | nil)) ::
          {:ok, Factor.t()}
          | {:error, :invalid_passkey | :unknown_passkey | {:invalid_passkey, Ecto.UUID.t()}}
  def used(rp, %{challenge: bytes} = assertion, find) when is_binary(bytes) do
    with {:ok, client_data} <- decoded(assertion["client_data_json"]),
         :ok <- answers(client_data, "webauthn.get", bytes),
         {:ok, credential_id} <- decoded(assertion["id"]),
         %Factor{} = factor <- find.(credential_id) || {:error, :unknown_passkey} do
      rp |> answered_by(assertion, client_data, bytes, factor) |> found(factor)
    else
      {:error, :unknown_passkey} = unknown -> unknown
      _refused -> {:error, :invalid_passkey}
    end
  end

  def used(_rp, _assertion, _find), do: {:error, :invalid_passkey}

  defp answered_by(rp, assertion, client_data, bytes, factor) do
    with :ok <- user_handle(assertion["user_handle"], factor),
         {:ok, auth_data} <- verified(rp, assertion, client_data, bytes, factor),
         :ok <- answered_once(bytes),
         do: counted(factor, auth_data.sign_count)
  end

  defp found(:ok, factor), do: {:ok, factor}
  defp found(_refused, factor), do: {:error, {:invalid_passkey, factor.person_id}}

  defp verified(rp, assertion, client_data, bytes, factor) do
    with {:ok, auth_data} <- decoded(assertion["authenticator_data"]),
         :ok <- assertion_data(auth_data),
         {:ok, signature} <- decoded(assertion["signature"]) do
      # The bytes are the caller's challenge. They are set on the struct: the type of wax_'s
      # options leaves `:bytes` out, so dialyzer would take the option for a call that fails.
      challenge =
        Wax.new_authentication_challenge(
          origin: rp.origin,
          rp_id: rp.id,
          user_verification: "required",
          allowed_cose_algs: @algorithms,
          allow_credentials: [{factor.passkey_credential_id, factor.passkey_public_key}],
          timeout: @challenge_seconds
        )

      challenge = %{challenge | bytes: bytes}

      Wax.authenticate(factor.passkey_credential_id, auth_data, signature, client_data, challenge)
    end
  end

  # The client data of a sign-in, for the caller's challenge. `wax_` raises on client data that is
  # JSON without the fields a browser writes, so their shape is checked first.
  defp answers(client_data, type, bytes) do
    case JSON.decode(client_data) do
      {:ok, %{"type" => ^type, "challenge" => challenge}} when is_binary(challenge) ->
        same(decoded(challenge), bytes)

      _other ->
        :error
    end
  end

  # The attestation object of a registration, as a browser sends it for a preference of "none":
  # the format "none", or "packed" for an authenticator that attests itself, with a new passkey's
  # key of an algorithm EHOS asked for. `wax_` raises on a map without these fields, on the other
  # formats' statements, on CBOR that holds a tag other than bytes or a simple value, and on a key
  # it cannot use, so their shape is checked first, and the authenticator data is read here.
  defp attestation_object(attestation) do
    with {:ok, %{"fmt" => format, "attStmt" => statement, "authData" => authenticator_data} = map,
          ""} <- CBOR.decode(attestation),
         true <- map_size(map) == 3,
         :ok <- statement(format, statement),
         %CBOR.Tag{tag: :bytes, value: data} when is_binary(data) <- authenticator_data,
         {:ok, key} <- new_key(data) do
      usable_key(key)
    else
      _other -> :error
    end
  end

  defp statement("none", statement) when statement == %{}, do: :ok

  defp statement(
         "packed",
         %{"alg" => alg, "sig" => %CBOR.Tag{tag: :bytes, value: sig}} = statement
       )
       when is_integer(alg) and is_binary(sig) and map_size(statement) == 2,
       do: :ok

  defp statement(_format, _statement), do: :error

  # The new passkey's key in a registration's authenticator data (WebAuthn, "Authenticator Data"):
  # the hash of the address, the flags, the count, then the attested credential data, and the
  # extensions when the flag ED is set. Each CBOR part holds only what `wax_` reads.
  defp new_key(
         <<_rp_id_hash::binary-32, extensions::1, 1::1, _flags::6, _count::32, _aaguid::binary-16,
           length::16, _id::binary-size(length), rest::binary>>
       ) do
    with {:ok, key, rest} <- CBOR.decode(rest),
         true <- plain?(key),
         :ok <- extensions(extensions, rest),
         do: {:ok, key}
  end

  defp new_key(_data), do: :error

  # The authenticator data of a sign-in: the hash of the address, the flags with no attested
  # credential data, the count, and the extensions when the flag ED is set, as plain CBOR.
  defp assertion_data(
         <<_rp_id_hash::binary-32, extensions::1, 0::1, _flags::6, _count::32, rest::binary>>
       ),
       do: extensions(extensions, rest)

  defp assertion_data(_data), do: :error

  defp extensions(0, ""), do: :ok

  defp extensions(1, data) do
    case CBOR.decode(data) do
      {:ok, %{} = extensions, ""} -> if plain?(extensions), do: :ok, else: :error
      _other -> :error
    end
  end

  defp extensions(_flag, _rest), do: :error

  # CBOR as an authenticator writes it: maps, lists, numbers, text, bytes and booleans.
  defp plain?(%CBOR.Tag{tag: :bytes, value: bytes}), do: is_binary(bytes)
  defp plain?(map) when is_struct(map), do: false

  defp plain?(map) when is_map(map),
    do: Enum.all?(map, fn {key, value} -> plain?(key) and plain?(value) end)

  defp plain?(list) when is_list(list), do: Enum.all?(list, &plain?/1)
  defp plain?(value), do: is_integer(value) or is_binary(value) or is_boolean(value)

  # A COSE key of ES256, a point on P-256, or of RS256 with a modulus of 2048 to 4096 bits
  # (RFC 9053). A point off the curve makes the check of a signature raise.
  defp usable_key(
         %{
           1 => 2,
           3 => -7,
           -1 => 1,
           -2 => %CBOR.Tag{tag: :bytes, value: <<x::256>>},
           -3 => %CBOR.Tag{tag: :bytes, value: <<y::256>>}
         } = key
       )
       when map_size(key) == 5,
       do: on_p256(x, y)

  defp usable_key(
         %{
           1 => 3,
           3 => -257,
           -1 => %CBOR.Tag{tag: :bytes, value: <<top, _::binary>> = modulus},
           -2 => %CBOR.Tag{tag: :bytes, value: exponent}
         } = key
       )
       when map_size(key) == 4 and top != 0 and byte_size(modulus) in 256..512 and
              is_binary(exponent) and byte_size(exponent) in 1..4,
       do: :ok

  defp usable_key(_other), do: :error

  @p256 0xFFFFFFFF00000001000000000000000000000000FFFFFFFFFFFFFFFFFFFFFFFF
  @p256_b 0x5AC635D8AA3A93E7B3EBBD55769886BC651D06B0CC53B0F63BCE3C3E27D2604B

  # y² = x³ - 3x + b, modulo p (SEC 2, secp256r1).
  defp on_p256(x, y) when x < @p256 and y < @p256 do
    if rem(y * y, @p256) == Integer.mod(x * x * x - 3 * x + @p256_b, @p256),
      do: :ok,
      else: :error
  end

  defp on_p256(_x, _y), do: :error

  defp same({:ok, given}, bytes) do
    if Plug.Crypto.secure_compare(given, bytes), do: :ok, else: :error
  end

  defp same(:error, _bytes), do: :error

  # The browser names the person in `userHandle` for a passkey it found by itself: it must be the
  # passkey's own.
  defp user_handle(nil, _factor), do: :ok
  defp user_handle("", _factor), do: :ok

  defp user_handle(encoded, factor) do
    case decoded(encoded) do
      {:ok, handle} when handle == factor.passkey_user_handle -> :ok
      _other -> {:error, :invalid_passkey}
    end
  end

  # Only one node keeps a challenge answered: the primary key refuses a second answer to it,
  # until the challenge would have ended anyway. The row outlives the challenge by a minute, since
  # the caller checked its age on another node's clock. Each one kept also clears those that
  # ended. It is kept before the count is checked, so a refused count still uses the challenge.
  defp answered_once(bytes) do
    now = DateTime.truncate(Ehos.Clock.current().utc_now(), :second)
    {_count, _rows} = Repo.delete_all(from c in PasskeyChallenge, where: c.expires_at <= ^now)

    {count, _rows} =
      Repo.insert_all(
        PasskeyChallenge,
        [
          %{
            challenge_hash: hash(bytes),
            expires_at: DateTime.add(now, @challenge_seconds + 60),
            inserted_at: now
          }
        ],
        on_conflict: :nothing,
        conflict_target: :challenge_hash
      )

    if count == 1, do: :ok, else: {:error, :invalid_passkey}
  end

  # Any count but 0 must grow, and only one node moves it. An authenticator that keeps no count
  # answers 0 each time; one that kept a count and answers 0 is a copy of it (WebAuthn,
  # "signCount").
  defp counted(%Factor{passkey_sign_count: 0}, 0), do: :ok
  defp counted(_factor, 0), do: {:error, :invalid_passkey}

  defp counted(factor, count) do
    {updated, _rows} =
      Repo.update_all(
        from(f in Factor, where: f.id == ^factor.id and f.passkey_sign_count < ^count),
        set: [passkey_sign_count: count, updated_at: Ehos.Clock.current().utc_now()]
      )

    if updated == 1, do: :ok, else: {:error, :invalid_passkey}
  end

  defp credential_descriptor(id), do: %{"type" => "public-key", "id" => encode(id)}

  defp transports(list) when is_list(list),
    do: list |> Enum.filter(&(&1 in ~w(usb nfc ble internal hybrid smart-card))) |> Enum.uniq()

  defp transports(_none), do: []

  defp decoded(value) when is_binary(value) and byte_size(value) <= 16_384,
    do: Base.url_decode64(value, padding: false)

  defp decoded(_value), do: :error

  defp encode(bytes), do: Base.url_encode64(bytes, padding: false)

  defp hash(bytes), do: :crypto.hash(:sha256, bytes)
end
