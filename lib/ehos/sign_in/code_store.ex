defmodule Ehos.SignIn.CodeStore do
  @moduledoc """
  The store of authorization codes attesto calls, on EHOS's table `sign_in_codes` (D-64), as
  `Attesto.CodeStore` has required since attesto 2.23.0.

  A row is keyed by the code's hash; the code itself is never stored. A code is live, claimed or
  redeemed. attesto compares a presentation with the grant before it writes anything, so a
  presentation with the wrong client, redirect URI or verifier leaves the code live. `claim/1`
  takes a live code in one statement, so two redemptions of one code cannot both get it. Once a
  redemption has completed, `finish/2` keeps what it issued, so a code presented again by its
  client is reported as reused, with the refresh family to revoke (RFC 9700 §4.14). A claimed
  code presented again, or cut off by a sign-out (`Ehos.SignInSessions.cut_off_codes/1`), is
  flagged revoked, and attesto revokes the refresh family its redemption then issues. The access
  token that redemption issued stays valid until it expires.

  The state is read from the columns that said it before attesto 2.23.0: `data` is NULL once the
  code was claimed, and `consumed_meta` holds the redemption. A node of the release before claims
  with the same condition and finishes into the same column while a release rolls out. A code
  such a node wrote and claimed keeps no grant, and is unknown here.

  `claim/1` is one statement, and joins any transaction it is called in: one that then rolls back
  would unclaim the code. The token endpoint therefore redeems a code outside any transaction.

  `prune/0`, which `Ehos.SignIn.Pruner` calls on a schedule, removes a row ten minutes after its
  code expired, once nothing can still be revoked through it: no access token linked to it is
  unexpired, and the refresh family its redemption issued has no token left.

  EHOS's access tokens are its own credentials (D-33), which nothing revokes one by one: the
  access-token link attesto's contract asks for is kept, and nothing in EHOS reads it yet.
  """

  @behaviour Attesto.CodeStore

  import Ecto.Query

  alias Ehos.Clock
  alias Ehos.Repo
  alias Ehos.Repo.Prune
  alias Ehos.SignInSessions
  alias Ehos.SignInSessions.Code

  @kept_after_expiry_seconds 600

  # Attesto.CodeStore: a claimed code is kept at least this long after its claim.
  @kept_after_claim_seconds 300

  # What attesto keeps of a code (Attesto.CodeStore, *Immutable grant*) and of its redemption, by
  # the names JSON stores them under. Read back by this list alone, so no other key becomes an atom.
  @data_keys Map.new(
               ~w(client_id redirect_uri code_challenge subject scope resource dpop_jkt family_id claims)a,
               &{Atom.to_string(&1), &1}
             )
  # `replay_retain_until` is the refresh family's fixed deadline, `nil` here: EHOS bounds a
  # family by its own limits (Ehos.SignIn.Token), not by attesto's `:family_ttl`. A marker
  # written before attesto 2.4.0 has no such key.
  @meta_keys Map.new(~w(family_id subject replay_retain_until)a, &{Atom.to_string(&1), &1})

  @doc """
  Removes the rows of codes that expired more than ten minutes ago and can revoke nothing more.
  """
  @spec prune() :: :ok
  def prune do
    # Rows another pass or a redemption holds are left for the next prune, so the two never wait
    # on each other.
    {cutoff, prunable} = prunable(Clock.unix_now())
    _deleted = Prune.delete_before(Code, :expires_at, cutoff, where: prunable)
    :ok
  end

  @doc false
  # What prune/0 deletes at `now`, apart so a test can read the plan of its batch.
  @spec prunable(integer()) :: {integer(), Ecto.Query.dynamic_expr()}
  def prunable(now) do
    {now - @kept_after_expiry_seconds,
     dynamic(
       [c],
       (not is_nil(c.consumed_meta) or is_nil(c.claimed_at) or
          c.claimed_at < ^(now - @kept_after_claim_seconds)) and
         (is_nil(c.access_token_expires_at) or c.access_token_expires_at < ^now) and
         fragment(
           "NOT EXISTS (SELECT 1 FROM sign_in_refresh_tokens AS t WHERE t.family_id = ?->>'family_id')",
           c.consumed_meta
         )
     )}
  end

  @impl true
  def put(%{code_hash: hash, data: data, expires_at: expires_at}) do
    # A hash already stored raises: a code is never replaced.
    _ = Repo.insert!(%Code{code_hash: hash, data: data, grant_data: data, expires_at: expires_at})
    :ok
  end

  @impl true
  def read(hash) do
    case Repo.get(Code, hash) do
      %Code{} = row -> snapshot(row)
      nil -> :error
    end
  end

  @impl true
  def claim(hash) do
    # The same condition a node of the release before spends a code with: `data IS NOT NULL`.
    {claimed, _rows} =
      Repo.update_all(
        from(c in Code,
          where: c.code_hash == ^hash and not is_nil(c.data),
          update: [
            set: [
              data: nil,
              grant_data: fragment("COALESCE(?, ?)", c.grant_data, c.data),
              claimed_at: ^Clock.unix_now()
            ]
          ]
        ),
        []
      )

    if claimed == 1, do: :ok, else: :error
  end

  @impl true
  def finish(hash, redemption) do
    :ok = Attesto.CodeStore.validate_redemption!(redemption)

    finished =
      Repo.update_all(
        from(c in claimed(hash), select: c.revoked),
        set: [consumed_meta: redemption]
      )

    case finished do
      {1, [revoked]} -> {:ok, revoked}
      {0, []} -> :error
    end
  end

  @impl true
  def flag_replay(hash) do
    case Repo.update_all(claimed(hash), set: [revoked: true]) do
      {1, _rows} -> :ok
      {0, _rows} -> :error
    end
  end

  @impl true
  def delete_unclaimed(criteria) when is_list(criteria) do
    {:ok,
     criteria
     |> Attesto.RevocationCriteria.new!()
     |> cut_off_criteria()
     |> SignInSessions.cut_off_codes()}
  end

  # attesto's contract suite sends a map and expects an ArgumentError. Without this clause,
  # Elixir's type checker reads Attesto.RevocationCriteria.new!/1 as taking lists alone and
  # refuses that call when the suite compiles.
  def delete_unclaimed(_criteria),
    do: raise(ArgumentError, "revocation criteria must be a keyword list")

  @impl true
  def record_access_token_for_code(hash, jti, expires_at) do
    linked =
      Repo.update_all(
        from(c in Code,
          where:
            c.code_hash == ^hash and is_nil(c.data) and not is_nil(c.grant_data) and
              is_nil(c.access_token_jti)
        ),
        set: [access_token_jti: jti, access_token_expires_at: expires_at]
      )

    case linked do
      {1, _rows} ->
        :ok

      {0, _rows} ->
        raise ArgumentError,
              "access-token linkage requires a claimed or redeemed code without a token"
    end
  end

  @impl true
  def revoke_access_token_for_code(hash) do
    _ =
      Repo.update_all(from(c in Code, where: c.code_hash == ^hash),
        set: [access_token_revoked: true]
      )

    :ok
  end

  @impl true
  def revoke_family_access_tokens(family) do
    _ = Repo.update_all(family_codes(family), set: [access_token_revoked: true])
    :ok
  end

  @doc false
  # The codes whose redemption issued the refresh family `family`, apart so a test can read the
  # plan: a redeemed code stays while its family has a token (#2020).
  @spec family_codes(String.t()) :: Ecto.Query.t()
  def family_codes(family),
    do: from(c in Code, where: fragment("?->>'family_id'", c.consumed_meta) == ^family)

  @impl true
  def access_token_revoked?(jti) do
    Repo.exists?(
      from c in Code,
        where:
          c.access_token_jti == ^jti and c.access_token_revoked and
            c.access_token_expires_at > ^Clock.unix_now()
    )
  end

  defp claimed(hash),
    do: from(c in SignInSessions.claimed_codes(), where: c.code_hash == ^hash)

  defp snapshot(%Code{grant_data: nil, data: nil}), do: :error

  defp snapshot(%Code{} = row) do
    {:ok,
     %{
       code_hash: row.code_hash,
       data: read_keys(row.grant_data || row.data, @data_keys),
       expires_at: row.expires_at,
       state: state(row),
       redemption: redemption(row.consumed_meta),
       revoked: row.revoked
     }}
  end

  defp state(%Code{consumed_meta: %{}}), do: :redeemed
  defp state(%Code{data: nil}), do: :claimed
  defp state(%Code{}), do: :live

  defp redemption(nil), do: nil

  defp redemption(meta),
    do: meta |> read_keys(@meta_keys) |> Map.put_new(:replay_retain_until, nil)

  # Attesto.RevocationCriteria, as Ehos.SignInSessions.cut_off_codes/1 takes them. EHOS's grants
  # name their session under `sid`, the one claim an index of `sign_in_codes` reads.
  defp cut_off_criteria(%{sid: sid, sid_claim: claim}) when is_binary(sid) and claim != "sid",
    do: raise(ArgumentError, "EHOS's grants name their session under sid alone")

  defp cut_off_criteria(%{subject: subject, client_id: client_id, sid: sid}) do
    [subject: subject, client_id: client_id, sids: sid && [sid]]
    |> Enum.reject(fn {_key, value} -> is_nil(value) end)
  end

  defp read_keys(stored, keys),
    do: Map.new(stored, fn {key, value} -> {Map.fetch!(keys, key), value} end)
end
