defmodule Ehos.Licensing.KeyRevocation do
  @moduledoc """
  Checks a statement that a signing key is revoked, as the answer to a report brings it once the
  standby key replaced a leaked one (D-212, D-236). It is a JWT with a `typ` of its own, so it is
  never taken for a license, signed by the key the release marks as the standby of the revoked
  key's edition, and it names a `kid` the release carries, so no statement revokes a standby key or
  a key that a later release brings.
  """

  alias Ehos.Licensing.{Keys, License}

  @typ "ehos-key-revocation+jwt"
  @alg "Ed25519"
  @header_keys ["jwk", "jku", "x5u", "x5c"]

  @typedoc """
  What a statement is checked against: the keys the release carries, by `kid`, with the edition
  and role of each; the `kid`s already revoked; and `now`, in seconds since the Unix epoch.
  """
  @type context :: %{
          keys: %{optional(String.t()) => Keys.key()},
          revoked_kids: MapSet.t(String.t()),
          now: integer()
        }

  @typedoc """
  Why a statement revokes nothing:

    * `:malformed` — not a signed JWT with a JSON header and claims;
    * `:typ` — the header's `typ` is not `ehos-key-revocation+jwt`;
    * `:alg` — the header's `alg` is not `Ed25519`;
    * `:key_in_header` — the header carries a key of its own (`jwk`, `jku`, `x5u`, `x5c`);
    * `:kid_unknown` — no key the release carries has the header's `kid`;
    * `:kid_revoked` — the key that signed it is revoked;
    * `:not_standby` — the key that signed it is not a standby key;
    * `:signature` — the signature does not hold;
    * `:iss` — not issued by `https://get-license.empowered.house`;
    * `:iat` — no `iat`, or issued ahead of the installation's clock by more than 60 seconds;
    * `:revoked_kid` — it names no signing key the release carries of the standby key's edition.
  """
  @type refusal ::
          :malformed
          | :typ
          | :alg
          | :key_in_header
          | :kid_unknown
          | :kid_revoked
          | :not_standby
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
         {:ok, standby_kid, standby} <- standby(header, context),
         {:ok, claims} <- signed_claims(standby.jwk, token),
         :ok <- issued(claims),
         :ok <- in_time(claims, context) do
      revoked_kid(claims, standby_kid, standby, context)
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

  defp standby(%{"kid" => kid}, context) when is_binary(kid) do
    cond do
      MapSet.member?(context.revoked_kids, kid) -> {:error, :kid_revoked}
      not Map.has_key?(context.keys, kid) -> {:error, :kid_unknown}
      context.keys[kid].role != :standby -> {:error, :not_standby}
      true -> {:ok, kid, Map.fetch!(context.keys, kid)}
    end
  end

  defp standby(_header, _context), do: {:error, :kid_unknown}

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

  defp in_time(%{"iat" => iat}, context) when is_integer(iat) do
    if iat <= context.now + License.skew(), do: :ok, else: {:error, :iat}
  end

  defp in_time(_claims, _context), do: {:error, :iat}

  defp revoked_kid(%{"revoked_kid" => kid}, standby_kid, standby, context)
       when is_binary(kid) and kid != standby_kid do
    case context.keys do
      %{^kid => %{edition: edition, role: :signing}} when edition == standby.edition -> {:ok, kid}
      _other -> {:error, :revoked_kid}
    end
  end

  defp revoked_kid(_claims, _standby_kid, _standby, _context), do: {:error, :revoked_kid}
end
