defmodule Ehos.Operator.Nats.Jwt do
  @moduledoc """
  The JWTs NATS accepts in operator mode, written and signed by the operator (D-206): the
  operator's own, an account's, signed by the operator's signing key, and a user's, signed by its
  account's key.

  They are the claims of NATS's JWT library, version 2: a header naming the algorithm
  `ed25519-nkey`, the claims in JSON, and an Ed25519 signature of the two by the issuer's key, each
  in base64url without padding. Every limit a claim leaves out counts as zero in NATS, so an
  account and a user state each of theirs, unlimited unless the caller narrows it.
  """

  alias Ehos.Operator.Nats.Nkey

  @header Base.url_encode64(~s({"typ":"JWT","alg":"ed25519-nkey"}), padding: false)

  # NATS's -1: no limit of its own, beyond the account's and the server's.
  @unlimited -1

  @account_limits %{
    "subs" => @unlimited,
    "data" => @unlimited,
    "payload" => @unlimited,
    "imports" => @unlimited,
    "exports" => @unlimited,
    "wildcards" => true,
    "conn" => @unlimited,
    "leaf" => @unlimited
  }

  @user_limits %{"subs" => @unlimited, "data" => @unlimited, "payload" => @unlimited}

  @doc """
  The operator's JWT, self-signed by its identity key `seed`, naming the keys that sign its
  accounts and the system account. `issued_at` is the claims' `iat`.
  """
  @spec operator(String.t(), keyword()) :: String.t()
  def operator(seed, opts) do
    public = Nkey.public_key(seed)

    claims(public, public, Keyword.fetch!(opts, :name), Keyword.fetch!(opts, :issued_at), %{
      "type" => "operator",
      "version" => 2,
      "signing_keys" => Keyword.fetch!(opts, :signing_keys),
      "system_account" => Keyword.fetch!(opts, :system_account)
    })
    |> signed(seed)
  end

  @doc """
  An account's JWT for the account `public_key`, signed by `signing_seed`, a signing key the
  operator's JWT names. Its limits are NATS's own, unlimited, except JetStream's, which are off
  until an account is given some.
  """
  @spec account(String.t(), String.t(), keyword()) :: String.t()
  def account(signing_seed, public_key, opts) do
    claims(
      Nkey.public_key(signing_seed),
      public_key,
      Keyword.fetch!(opts, :name),
      Keyword.fetch!(opts, :issued_at),
      %{"type" => "account", "version" => 2, "limits" => @account_limits}
    )
    |> signed(signing_seed)
  end

  @doc """
  A user's JWT for the user `public_key`, signed by its account's key `account_seed`. The user may
  publish and subscribe on every subject its account has, with no limit of its own, and its JWT
  does not expire.
  """
  @spec user(String.t(), String.t(), keyword()) :: String.t()
  def user(account_seed, public_key, opts) do
    claims(
      Nkey.public_key(account_seed),
      public_key,
      Keyword.fetch!(opts, :name),
      Keyword.fetch!(opts, :issued_at),
      Map.merge(@user_limits, %{"type" => "user", "version" => 2, "pub" => %{}, "sub" => %{}})
    )
    |> signed(account_seed)
  end

  @doc """
  The claims of `token` once its signature is checked against the issuer it names, or `:error`
  when it is not a JWT of this form or its signature does not hold.
  """
  @spec verify(String.t()) :: {:ok, map()} | :error
  def verify(token) do
    with [@header, payload, signature] <- String.split(token, "."),
         {:ok, json} <- Base.url_decode64(payload, padding: false),
         {:ok, %{"iss" => issuer} = claims} <- Jason.decode(json),
         {:ok, signature} <- Base.url_decode64(signature, padding: false),
         true <- Nkey.verify?(issuer, @header <> "." <> payload, signature) do
      {:ok, claims}
    else
      _ -> :error
    end
  end

  defp claims(issuer, subject, name, issued_at, nats) do
    claims = %{
      "iat" => DateTime.to_unix(issued_at),
      "iss" => issuer,
      "name" => name,
      "sub" => subject,
      "nats" => nats
    }

    # NATS's `jti`: the claims without it, hashed with SHA-512/256, in base32 without padding.
    jti = :crypto.hash(:sha512_256, Jason.encode!(claims)) |> Base.encode32(padding: false)
    Map.put(claims, "jti", jti)
  end

  defp signed(claims, seed) do
    payload = claims |> Jason.encode!() |> Base.url_encode64(padding: false)
    signature = Nkey.sign(seed, @header <> "." <> payload) |> Base.url_encode64(padding: false)
    @header <> "." <> payload <> "." <> signature
  end
end
