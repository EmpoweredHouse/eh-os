defmodule Ehos.Licensing.License do
  @moduledoc """
  A license as the installation checks it with no network call (D-212, "The license"): a JWT
  signed with Ed25519 under one of the keys the release carries, whose claims say the edition, the
  features it turns on, how often the installation reports, and from when and until when it
  holds.

  `verify/2` is the whole check: it takes what it checks against, the trusted keys, the revoked
  keys and licenses, the installation's identifier and the time, and reads nothing else, so the
  same check runs when a license is installed and when a node loads it again.
  """

  @enforce_keys [:jti, :edition, :org, :features, :report, :iat, :nbf, :exp, :kid, :token]
  defstruct @enforce_keys

  @typedoc """
  A license that passed the check: its claims, the `kid` that signed it and the token as it was
  signed. `exp` is `nil` for a CE license, which never ends.
  """
  @type t :: %__MODULE__{
          jti: String.t(),
          edition: :ce | :ee,
          org: String.t(),
          features: [String.t()],
          report: 1..30 | :none,
          iat: integer(),
          nbf: integer(),
          exp: integer() | nil,
          kid: String.t(),
          token: String.t()
        }

  @typedoc """
  What a license is checked against: `keys`, the public keys the release trusts, by `kid`, each
  with the edition it may sign;
  `revoked_kids` and `revoked_jtis`, what the release and the installation's answers revoked;
  `sub`, the installation's identifier; `now`, in seconds since the Unix epoch; and `margin`, how
  many seconds past its `exp` an EE license is still held: none when it is installed, a day when
  it is loaded again, so a clock that jumped ahead does not lose it.
  """
  @type context :: %{
          keys: %{optional(String.t()) => Ehos.Licensing.Keys.key()},
          revoked_kids: MapSet.t(String.t()),
          revoked_jtis: MapSet.t(String.t()),
          sub: String.t(),
          now: integer(),
          margin: non_neg_integer()
        }

  @typedoc """
  Why a token is no license, each a rule of D-212's check:

    * `:malformed` — not a signed JWT with a JSON header and claims;
    * `:typ` — the header's `typ` is not `ehos-license+jwt`;
    * `:alg` — the header's `alg` is not `Ed25519`;
    * `:key_in_header` — the header carries a key of its own (`jwk`, `jku`, `x5u`, `x5c`);
    * `:kid_unknown` — no key the release carries has the header's `kid`;
    * `:kid_revoked` — the key that signed it is revoked;
    * `:signature` — the signature does not hold;
    * `:kid_edition` — the key that signed it may not sign it: a key marked `ce` signs only a CE
      license that reports, and a key marked `ee` signs an EE license or a CE license with
      `report` `none` (D-236);
    * `:iss` — not issued by `https://get-license.empowered.house`;
    * `:sub` — issued to another installation;
    * `:claims` — a claim missing, or not of its type (`org`, `jti`, `iat`, `nbf`);
    * `:edition` — neither `ce` nor `ee`;
    * `:features` — not a list of names, or a CE license that names any;
    * `:report` — neither a number of days from 1 to 30 nor `none`;
    * `:iat` — issued ahead of the installation's clock by more than 60 seconds;
    * `:exp` — an EE license with no `exp`, or one not after its `nbf`, a CE license with one;
    * `:expired` — an EE license whose `exp` has passed;
    * `:jti_revoked` — the license itself is revoked.
  """
  @type refusal ::
          :malformed
          | :typ
          | :alg
          | :key_in_header
          | :kid_unknown
          | :kid_revoked
          | :signature
          | :kid_edition
          | :iss
          | :sub
          | :claims
          | :edition
          | :features
          | :report
          | :iat
          | :exp
          | :expired
          | :jti_revoked

  @typ "ehos-license+jwt"
  @alg "Ed25519"
  @iss "https://get-license.empowered.house"
  # How far ahead of the installation's clock a license may have been issued, in seconds.
  @skew 60
  @header_keys ["jwk", "jku", "x5u", "x5c"]
  @max_length 16_000

  @doc "The issuer every license names."
  @spec issuer() :: String.t()
  def issuer, do: @iss

  @doc "The header's `typ` every license carries."
  @spec typ() :: String.t()
  def typ, do: @typ

  @doc "How far, in seconds, an `iat` may be ahead of the installation's clock."
  @spec skew() :: pos_integer()
  def skew, do: @skew

  @doc "The longest token the installation keeps, in bytes."
  @spec max_length() :: pos_integer()
  def max_length, do: @max_length

  @doc "Checks `token` against `context`, every rule of D-212, and gives the license it is."
  @spec verify(term(), context()) :: {:ok, t()} | {:error, refusal()}
  def verify(token, context) when is_binary(token) and byte_size(token) <= @max_length do
    with {:ok, header} <- header(token),
         :ok <- header_holds(header),
         {:ok, kid, key} <- trusted_key(header, context),
         {:ok, claims} <- signed_claims(key.jwk, token),
         {:ok, license} <- license(claims, kid, token),
         :ok <- edition_signed(license, key),
         :ok <- issued(claims, context),
         :ok <- in_time(license, context) do
      not_revoked(license, context)
    end
  end

  def verify(_token, _context), do: {:error, :malformed}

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

  defp trusted_key(%{"kid" => kid}, context) when is_binary(kid) do
    cond do
      MapSet.member?(context.revoked_kids, kid) -> {:error, :kid_revoked}
      Map.has_key?(context.keys, kid) -> {:ok, kid, Map.fetch!(context.keys, kid)}
      true -> {:error, :kid_unknown}
    end
  end

  defp trusted_key(_header, _context), do: {:error, :kid_unknown}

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

  defp license(claims, kid, token) do
    with :ok <- claims_typed(claims),
         {:ok, edition} <- edition(claims["edition"]),
         {:ok, features} <- features(edition, claims["features"]),
         {:ok, report} <- report(claims["report"]),
         {:ok, exp} <- exp(edition, claims) do
      {:ok,
       %__MODULE__{
         jti: claims["jti"],
         edition: edition,
         org: claims["org"],
         features: features,
         report: report,
         iat: claims["iat"],
         nbf: claims["nbf"],
         exp: exp,
         kid: kid,
         token: token
       }}
    end
  end

  # D-236: a key marked `ce` signs only a CE license that reports; `report` `none` stops the
  # call that brings revocations, so only a key marked `ee` signs a license that has it.
  defp edition_signed(%__MODULE__{edition: :ce, report: :none}, %{edition: :ee}), do: :ok
  defp edition_signed(%__MODULE__{edition: :ce, report: :none}, _key), do: {:error, :kid_edition}
  defp edition_signed(%__MODULE__{edition: edition}, %{edition: edition}), do: :ok
  defp edition_signed(_license, _key), do: {:error, :kid_edition}

  defp claims_typed(%{"org" => org, "jti" => jti, "iat" => iat, "nbf" => nbf})
       when is_binary(org) and is_binary(jti) and jti != "" and is_integer(iat) and
              is_integer(nbf),
       do: :ok

  defp claims_typed(_claims), do: {:error, :claims}

  defp edition("ce"), do: {:ok, :ce}
  defp edition("ee"), do: {:ok, :ee}
  defp edition(_edition), do: {:error, :edition}

  defp features(:ce, []), do: {:ok, []}
  defp features(:ce, _features), do: {:error, :features}

  defp features(:ee, features) when is_list(features) do
    if Enum.all?(features, &is_binary/1),
      do: {:ok, Enum.uniq(features)},
      else: {:error, :features}
  end

  defp features(:ee, _features), do: {:error, :features}

  defp report("none"), do: {:ok, :none}
  defp report(days) when is_integer(days) and days in 1..30, do: {:ok, days}
  defp report(_days), do: {:error, :report}

  defp exp(:ce, claims) when not is_map_key(claims, "exp"), do: {:ok, nil}

  defp exp(:ee, %{"exp" => exp, "nbf" => nbf}) when is_integer(exp) and exp > nbf,
    do: {:ok, exp}

  defp exp(_edition, _claims), do: {:error, :exp}

  defp issued(%{"iss" => @iss, "sub" => sub}, %{sub: sub}), do: :ok
  defp issued(%{"iss" => @iss}, _context), do: {:error, :sub}
  defp issued(_claims, _context), do: {:error, :iss}

  defp in_time(%__MODULE__{iat: iat}, %{now: now}) when iat > now + @skew,
    do: {:error, :iat}

  defp in_time(%__MODULE__{edition: :ee, exp: exp}, %{now: now, margin: margin})
       when exp + margin <= now,
       do: {:error, :expired}

  defp in_time(_license, _context), do: :ok

  defp not_revoked(license, context) do
    if MapSet.member?(context.revoked_jtis, license.jti),
      do: {:error, :jti_revoked},
      else: {:ok, license}
  end
end
