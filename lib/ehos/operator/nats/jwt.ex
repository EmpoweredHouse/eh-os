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
  unless `:jetstream` gives them (D-206): `storage`, the bytes its streams may hold on disk in
  all, `streams` and `consumers`, how many it may have, and `stream_max_bytes`, the most one
  stream may hold, which every stream must then state. Nothing of it is kept in memory. With
  `:limits`, the limits are those, as `account_limits/1` or a JWT the server holds states them,
  in place of `:jetstream`'s. `:revocations` maps each user's public key the account revokes to a
  time in Unix seconds: NATS refuses every JWT of that user issued then or before.
  """
  @spec account(String.t(), String.t(), keyword()) :: String.t()
  def account(signing_seed, public_key, opts) do
    limits = Keyword.get_lazy(opts, :limits, fn -> account_limits(opts[:jetstream]) end)

    claims(
      Nkey.public_key(signing_seed),
      public_key,
      Keyword.fetch!(opts, :name),
      Keyword.fetch!(opts, :issued_at),
      %{"type" => "account", "version" => 2, "limits" => limits}
      |> revoking(Keyword.get(opts, :revocations, %{}))
    )
    |> signed(signing_seed)
  end

  defp revoking(nats, revocations) when map_size(revocations) == 0, do: nats
  defp revoking(nats, revocations), do: Map.put(nats, "revocations", revocations)

  @doc """
  The request that removes the accounts `public_keys` from the server's resolver, as
  `$SYS.REQ.CLAIMS.DELETE` takes it: claims about themselves, signed by `signing_seed`, a key the
  server trusts as its operator's.
  """
  @spec deletion(String.t(), [String.t()], DateTime.t()) :: String.t()
  def deletion(signing_seed, public_keys, issued_at) do
    public = Nkey.public_key(signing_seed)

    claims(public, public, "ehos-delete", issued_at, %{
      "type" => "generic",
      "version" => 2,
      "accounts" => public_keys
    })
    |> signed(signing_seed)
  end

  @doc """
  The limits an account's JWT states, with JetStream's from `jetstream` as `account/3` takes them,
  or none: what the operator compares with the JWT the server holds.
  """
  @spec account_limits(map() | nil) :: map()
  def account_limits(jetstream), do: Map.merge(@account_limits, jetstream(jetstream))

  defp jetstream(nil), do: %{}

  defp jetstream(%{storage: storage, streams: streams, consumers: consumers} = limits),
    do: %{
      "mem_storage" => 0,
      "disk_storage" => storage,
      "streams" => streams,
      "consumer" => consumers,
      "mem_max_stream_bytes" => 0,
      "disk_max_stream_bytes" => limits.stream_max_bytes,
      "max_bytes_required" => true,
      "max_ack_pending" => @unlimited
    }

  @doc """
  A user's JWT for the user `public_key`, signed by its account's key `account_seed`. The user may
  publish only on the subjects `:publish` lists and subscribe only on those `:subscribe` lists,
  when given (an empty list allows none), and on every subject its account has otherwise, with no
  limit of its own. Its JWT expires at `:expires_at` when given, and never otherwise.
  """
  @spec user(String.t(), String.t(), keyword()) :: String.t()
  def user(account_seed, public_key, opts) do
    claims(
      Nkey.public_key(account_seed),
      public_key,
      Keyword.fetch!(opts, :name),
      Keyword.fetch!(opts, :issued_at),
      Map.merge(@user_limits, %{
        "type" => "user",
        "version" => 2,
        "pub" => allowed(opts[:publish]),
        "sub" => allowed(opts[:subscribe])
      }),
      Keyword.get(opts, :expires_at)
    )
    |> signed(account_seed)
  end

  defp allowed(nil), do: %{}
  # NATS restricts a direction only when it lists a subject: an empty list allows none.
  defp allowed([]), do: %{"deny" => [">"]}
  defp allowed(subjects), do: %{"allow" => subjects}

  defp claims(issuer, subject, name, issued_at, nats, expires_at \\ nil) do
    claims =
      %{
        "iat" => DateTime.to_unix(issued_at),
        "iss" => issuer,
        "name" => name,
        "sub" => subject,
        "nats" => nats
      }
      |> then(&if(expires_at, do: Map.put(&1, "exp", DateTime.to_unix(expires_at)), else: &1))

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
