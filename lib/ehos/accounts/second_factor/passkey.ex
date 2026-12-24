defmodule Ehos.Accounts.SecondFactor.Passkey do
  @moduledoc """
  The WebAuthn part of a passkey (D-257): the options a browser needs to make one or to use one,
  and the check of its answer with `wax_`. A passkey is made and used with user verification
  required, so the device asks for a fingerprint, a face or a PIN, and it is bound to the
  console's address, which `relying_party` names.

  The challenge of a registration stays with the caller, which keeps it on the server. The
  challenge of a sign-in is a row that the check takes, so it is accepted once, on any node.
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
  another address made, without user verification, or that does not decode.
  """
  @spec registered(Wax.Challenge.t(), binary(), term()) ::
          {:ok, credential()} | {:error, :invalid_passkey}
  def registered(%Wax.Challenge{} = challenge, user_handle, %{} = registration) do
    with {:ok, attestation} <- decoded(registration["attestation_object"]),
         {:ok, client_data} <- decoded(registration["client_data_json"]),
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
  The options of a sign-in with a passkey at `rp`, with a new challenge kept for
  #{div(@challenge_seconds, 60)} minutes. `allowed` holds the ids of the passkeys the browser may
  use; empty, the browser offers the passkeys it holds for the console's address.
  """
  @spec sign_in_options(relying_party(), [binary()]) :: map()
  def sign_in_options(rp, allowed) do
    bytes = :crypto.strong_rand_bytes(32)
    now = DateTime.truncate(Ehos.Clock.current().utc_now(), :second)

    # Each new challenge also clears the ones that ended, so the table keeps only live ones.
    {_count, _rows} = Repo.delete_all(from c in PasskeyChallenge, where: c.expires_at <= ^now)

    Repo.insert!(%PasskeyChallenge{
      challenge_hash: hash(bytes),
      expires_at: DateTime.add(now, @challenge_seconds),
      inserted_at: now
    })

    %{
      "challenge" => encode(bytes),
      "rpId" => rp.id,
      "allowCredentials" => Enum.map(allowed, &credential_descriptor/1),
      "userVerification" => "required",
      "timeout" => @timeout_ms
    }
  end

  @doc """
  The passkey that `assertion` names, among `factors`, once `assertion` answers a live challenge of
  `sign_in_options/2` at `rp`, with user verification, under the passkey's key. The challenge is
  used whatever the answer, so no answer is checked twice. It moves the passkey's signature count
  forward, and refuses one that does not grow, unless the authenticator counts nothing, as a
  passkey that syncs between devices does.

  It refuses with `:invalid_passkey`, and with `:unknown_passkey` for a passkey none of `factors`
  is, which the caller may record apart.
  """
  @spec used(relying_party(), term(), (binary() -> Factor.t() | nil)) ::
          {:ok, Factor.t()} | {:error, :invalid_passkey | :unknown_passkey}
  def used(rp, %{} = assertion, find) do
    with {:ok, client_data} <- decoded(assertion["client_data_json"]),
         {:ok, bytes} <- challenge_of(client_data),
         :ok <- take_challenge(bytes),
         {:ok, credential_id} <- decoded(assertion["id"]),
         %Factor{} = factor <- find.(credential_id) || {:error, :unknown_passkey},
         :ok <- user_handle(assertion["user_handle"], factor),
         {:ok, auth_data} <- verified(rp, assertion, client_data, bytes, factor),
         :ok <- counted(factor, auth_data.sign_count) do
      {:ok, factor}
    else
      {:error, :unknown_passkey} = unknown -> unknown
      _refused -> {:error, :invalid_passkey}
    end
  end

  def used(_rp, _assertion, _find), do: {:error, :invalid_passkey}

  @doc "The id of the passkey an answer names, decoded, or `:error`."
  @spec credential_id(term()) :: {:ok, binary()} | :error
  def credential_id(%{"id" => id}), do: decoded(id)
  def credential_id(_assertion), do: :error

  defp verified(rp, assertion, client_data, bytes, factor) do
    with {:ok, auth_data} <- decoded(assertion["authenticator_data"]),
         {:ok, signature} <- decoded(assertion["signature"]) do
      # The bytes are the challenge just taken. They are set on the struct: the type of wax_'s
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
        |> Map.put(:bytes, bytes)

      Wax.authenticate(factor.passkey_credential_id, auth_data, signature, client_data, challenge)
    end
  end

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

  # Only one node takes a challenge: a second answer to it is refused.
  defp take_challenge(bytes) do
    now = DateTime.truncate(Ehos.Clock.current().utc_now(), :second)

    {count, _rows} =
      Repo.delete_all(
        from c in PasskeyChallenge,
          where: c.challenge_hash == ^hash(bytes) and c.expires_at > ^now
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

  defp challenge_of(client_data) do
    with {:ok, %{"challenge" => challenge}} <- JSON.decode(client_data), do: decoded(challenge)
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
