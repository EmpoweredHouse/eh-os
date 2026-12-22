defmodule Ehos.Licensing.KeyRevocation do
  @moduledoc """
  Checks a statement that a key is revoked, as the answer to a report brings it once a recovery
  key replaced a leaked one (D-212, D-254). It is a JWT with a `typ` of its own, so it is never
  taken for a license, signed by the recovery key of the revoked key's edition, and it names a
  `kid` the release carries, so no statement revokes a recovery key or a key that a later release
  brings. So the Community recovery key revokes the Community key, and the Enterprise recovery key
  the Enterprise key or the closed-network key.
  """

  alias Ehos.Licensing.{Keys, License}

  @typ "ehos-key-revocation+jwt"
  @alg "Ed25519"
  @header_keys ["jwk", "jku", "x5u", "x5c"]

  @typedoc """
  What a statement is checked against: the keys the release carries, by `kid`, with the role and
  edition of each, and the `kid`s already revoked.
  """
  @type context :: %{
          keys: %{optional(String.t()) => Keys.key()},
          revoked_kids: MapSet.t(String.t())
        }

  @typedoc """
  Why a statement revokes nothing:

    * `:malformed` — not a signed JWT with a JSON header and claims;
    * `:typ` — the header's `typ` is not `ehos-key-revocation+jwt`;
    * `:alg` — the header's `alg` is not `Ed25519`;
    * `:key_in_header` — the header carries a key of its own (`jwk`, `jku`, `x5u`, `x5c`);
    * `:kid_unknown` — no key the release carries has the header's `kid`;
    * `:kid_revoked` — the key that signed it is revoked;
    * `:not_recovery` — the key that signed it is not a recovery key;
    * `:signature` — the signature does not hold;
    * `:iss` — not issued by `https://get-license.empowered.house`;
    * `:iat` — no `iat`, or an `iat` that is not a time in seconds;
    * `:revoked_kid` — it names no key the release carries, other than a recovery key, of the
      recovery key's edition.
  """
  @type refusal ::
          :malformed
          | :typ
          | :alg
          | :key_in_header
          | :kid_unknown
          | :kid_revoked
          | :not_recovery
          | :signature
          | :iss
          | :iat
          | :revoked_kid

  @doc "The header's `typ` every statement carries."
  @spec typ() :: String.t()
  def typ, do: @typ

  @doc "Checks `token` against `context`, and gives the `kid` it revokes."
  @spec verify(term(), context()) :: {:ok, String.t()} | {:error, refusal()}
  def verify(token, context) when is_binary(token) do
    with :ok <- short(token),
         {:ok, header} <- header(token),
         :ok <- header_holds(header),
         {:ok, recovery_kid, recovery} <- recovery(header, context),
         {:ok, claims} <- signed_claims(recovery.jwk, token),
         :ok <- issued(claims),
         :ok <- issued_at(claims) do
      revoked_kid(claims, recovery_kid, recovery, context)
    end
  end

  def verify(_token, _context), do: {:error, :malformed}

  defp short(token) do
    if byte_size(token) <= License.max_length(), do: :ok, else: {:error, :malformed}
  end

  # JOSE raises on a token it cannot split or decode.
  defp header(token) do
    case Jason.decode(JOSE.JWS.peek_protected(token)) do
      {:ok, %{} = header} -> {:ok, header}
      _other -> {:error, :malformed}
    end
  rescue
    _ -> {:error, :malformed}
  end

  defp header_holds(%{"typ" => @typ, "alg" => @alg} = header) do
    if Enum.any?(@header_keys, &Map.has_key?(header, &1)),
      do: {:error, :key_in_header},
      else: :ok
  end

  defp header_holds(%{"typ" => @typ}), do: {:error, :alg}
  defp header_holds(_header), do: {:error, :typ}

  defp recovery(%{"kid" => kid}, context) when is_binary(kid) do
    cond do
      MapSet.member?(context.revoked_kids, kid) -> {:error, :kid_revoked}
      not Map.has_key?(context.keys, kid) -> {:error, :kid_unknown}
      not Keys.recovery?(context.keys[kid].role) -> {:error, :not_recovery}
      true -> {:ok, kid, Map.fetch!(context.keys, kid)}
    end
  end

  defp recovery(_header, _context), do: {:error, :kid_unknown}

  defp signed_claims(jwk, token) do
    case JOSE.JWS.verify_strict(jwk, [@alg], token) do
      {true, payload, _jws} -> decoded(payload)
      _refused -> {:error, :signature}
    end
  rescue
    _ -> {:error, :signature}
  end

  defp decoded(payload) do
    case Jason.decode(payload) do
      {:ok, %{} = claims} -> {:ok, claims}
      _other -> {:error, :malformed}
    end
  end

  defp issued(%{"iss" => iss}) do
    if iss == License.issuer(), do: :ok, else: {:error, :iss}
  end

  defp issued(_claims), do: {:error, :iss}

  # A statement only revokes, and only a recovery key signs one, so its `iat` is not held to the
  # clock: an installation whose clock runs behind still drops a leaked key.
  defp issued_at(%{"iat" => iat}) when is_integer(iat), do: :ok
  defp issued_at(_claims), do: {:error, :iat}

  defp revoked_kid(%{"revoked_kid" => kid}, recovery_kid, recovery, context)
       when is_binary(kid) and kid != recovery_kid do
    with %{^kid => %{edition: edition, role: role}} when edition == recovery.edition <-
           context.keys,
         false <- Keys.recovery?(role) do
      {:ok, kid}
    else
      _other -> {:error, :revoked_kid}
    end
  end

  defp revoked_kid(_claims, _recovery_kid, _recovery, _context), do: {:error, :revoked_kid}
end
