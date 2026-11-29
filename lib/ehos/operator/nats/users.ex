defmodule Ehos.Operator.Nats.Users do
  @moduledoc """
  The NATS user of an application's bus proxy in an environment (D-206): issued by the operator,
  signed by the environment's account key, with a new key each time. It may publish only on the
  subjects its proxy's rights name (`Ehos.Operator.BusProxy.rights/1`) and receive only on an inbox
  of its own, `_INBOX.<its public key>.>`, which the proxy derives from its seed.

  A user expires 30 days after it is issued, and is issued again after 20, so a copied credential
  does not outlive both. `next/4` says, from the user a proxy holds, whether it is kept or issued
  again. A user replaced while it is still valid, whatever the reason, is to be revoked once the
  proxy no longer uses it: so once a proxy has rolled out, one user of it works, and a narrowing
  leaves no earlier user with the rights it takes away.
  """

  alias Ehos.Operator.Nats.{Jwt, Nkey}

  @lifetime 30 * 24 * 3600
  @renewal 20 * 24 * 3600

  @typedoc "A user as the operator issues it: its seed and its JWT."
  @type user :: %{seed: String.t(), jwt: String.t()}

  @typedoc """
  What a user's JWT says: its public key, its account's, when it was issued, in Unix seconds, and
  the subjects it may publish on, sorted.
  """
  @type claims :: %{
          public_key: String.t(),
          account: String.t(),
          issued_at: integer(),
          publish: [String.t()]
        }

  @doc "How long a user lasts, in seconds; a revocation is kept as long."
  @spec lifetime() :: pos_integer()
  def lifetime, do: @lifetime

  @doc """
  A new user of the account `account_seed`, named `name`, that may publish on `publish` and receive
  on its own inbox, issued at `now` and expiring 30 days later.
  """
  @spec issue(String.t(), String.t(), [String.t()], DateTime.t()) :: user()
  def issue(account_seed, name, publish, now) do
    seed = Nkey.new(:user)
    public_key = Nkey.public_key(seed)

    jwt =
      Jwt.user(account_seed, public_key,
        name: name,
        issued_at: now,
        expires_at: DateTime.add(now, @lifetime),
        publish: publish,
        subscribe: [inbox(public_key)]
      )

    %{seed: seed, jwt: jwt}
  end

  @doc "The subjects a user of `public_key` receives its replies on."
  @spec inbox(String.t()) :: String.t()
  def inbox(public_key), do: "_INBOX.#{public_key}.>"

  @doc """
  What `jwt`, a user's JWT the operator issued, says, or `:error` when it is not one. Its signature
  is not checked: the operator reads only what it wrote, where only it writes.
  """
  @spec claims(String.t()) :: {:ok, claims()} | :error
  def claims(jwt) when is_binary(jwt) do
    with [_header, payload, _signature] <- String.split(jwt, "."),
         {:ok, json} <- Base.url_decode64(payload, padding: false),
         {:ok, %{"sub" => sub, "iss" => iss, "iat" => iat, "nats" => nats}}
         when is_binary(sub) and is_binary(iss) and is_integer(iat) <- Jason.decode(json) do
      {:ok, %{public_key: sub, account: iss, issued_at: iat, publish: publish(nats)}}
    else
      _ -> :error
    end
  end

  def claims(_jwt), do: :error

  @doc """
  What becomes of the user a proxy holds, `held`, its claims or nil when it holds none it can read,
  for a proxy that must publish on `publish`, in the account `account`, a public key, at `now`:

    * `:keep` — the same account and rights, issued less than 20 days ago, and not revoked;
    * `:issue` — a new user, the one held being of another account or expired: it works no more;
    * `{:replace, public_key}` — a new user, the one held to be revoked, since it is still valid:
      its rights differ, it is 20 days old, or the account revokes it already, when it is revoked
      again, so that a revocation recorded by a pass that stopped before NATS took it is pushed.

  `revoked` are the public keys the account revokes.
  """
  @spec next(claims() | nil, String.t(), [String.t()], {[String.t()], DateTime.t()}) ::
          :keep | :issue | {:replace, String.t()}
  def next(nil, _account, _publish, _revoked_now), do: :issue

  def next(%{account: held}, account, _publish, _revoked_now) when held != account, do: :issue

  def next(%{public_key: public_key} = claims, _account, publish, {revoked, now}) do
    age = DateTime.to_unix(now) - claims.issued_at

    cond do
      age >= @lifetime -> :issue
      public_key in revoked -> {:replace, public_key}
      claims.publish != Enum.sort(publish) -> {:replace, public_key}
      age >= @renewal -> {:replace, public_key}
      true -> :keep
    end
  end

  defp publish(%{"pub" => %{"allow" => allowed}}) when is_list(allowed), do: Enum.sort(allowed)
  defp publish(_nats), do: []
end
