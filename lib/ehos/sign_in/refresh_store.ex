defmodule Ehos.SignIn.RefreshStore do
  @moduledoc """
  attesto's store of refresh tokens, on EHOS's tables `sign_in_refresh_tokens` and
  `sign_in_revoked_families` (D-64).

  A row is keyed by the token's hash; the token itself is never stored. A sign-in's tokens are
  one family: each rotation consumes its parent and inserts the child, and a consumed token
  presented again revokes the family (RFC 9700 §4.14). EHOS rotates with no retry window
  (`rotation_grace_seconds: 0`), so a successor is never kept: the only successor state written is
  attesto's strict-mode tombstone.

  Rotation and revocation of one family are serialized by a transaction-scoped advisory lock on
  the family, so a revocation cannot interleave with a rotation and leave a live child. Both join
  a transaction the caller opened, and commit or roll back with it. A revoked family's marker is
  kept for good, as `Attesto.RefreshStore` requires; there is one per detected reuse.

  Rows are removed at least as long after their token expired as their client's absolute limit,
  the installation's for a workload's pages (twelve hours unless it sets another, D-113) and
  seven days for the terminal's (D-89), by `prune/0`, which `Ehos.SignIn.Pruner` calls on a
  schedule. A consumed row is what tells a reused token from an unknown one, and none of its family
  can be issued later than its client's absolute limit after the sign-in: kept that long, a token
  rotated away revokes its family for as long as the family can live.
  """

  @behaviour Attesto.RefreshStore

  import Ecto.Query

  alias Ehos.Clock
  alias Ehos.Repo
  alias Ehos.Repo.Prune
  alias Ehos.SignIn.{Client, RefreshToken, RevokedFamily}

  # What attesto keeps of a refresh token's grant (Attesto.RefreshStore, *Record contract*), by
  # the names JSON stores them under. Read back by this list alone, so no other key becomes an atom.
  @data_keys Map.new(
               ~w(subject scope resource client_id dpop_jkt acr auth_time claims)a,
               &{Atom.to_string(&1), &1}
             )
  @successor_keys Map.new(~w(retry_until recoverable)a, &{Atom.to_string(&1), &1})

  @doc """
  Removes the rows of tokens that expired longer ago than their client's absolute limit: the
  installation's for a workload's pages (twelve hours unless it sets another, D-66, D-113), seven
  days for the terminal's (D-89).
  """
  @spec prune() :: :ok
  def prune do
    # As long as a sign-in lives: its family can live no longer. Rows another pass or a sign-out
    # holds are left for the next prune, so the two never wait on each other. Each client's rows
    # by its own limit, which may be the longer of the two (D-113).
    workload_kept = now() - Client.limits(:workload).absolute
    terminal_kept = now() - Client.limits(:terminal).absolute
    terminal = Client.terminal_id()

    _deleted =
      Prune.delete_before(RefreshToken, :expires_at, max(workload_kept, terminal_kept),
        where:
          dynamic(
            [t],
            (fragment("?->>'client_id' = ?", t.data, ^terminal) and t.expires_at < ^terminal_kept) or
              (fragment("?->>'client_id' IS DISTINCT FROM ?", t.data, ^terminal) and
                 t.expires_at < ^workload_kept)
          )
      )

    :ok
  end

  @doc """
  Revokes every sign-in of `client_id` for the person `subject`: each family, as `revoke_family/1`
  does. The terminal's sign-ins name no session (D-89), so a password changed or reset ends them
  here rather than through the sessions it ends.
  """
  @spec revoke_subject(String.t(), String.t()) :: :ok
  def revoke_subject(client_id, subject) do
    families =
      Repo.all(
        from t in RefreshToken,
          where:
            fragment("?->>'client_id'", t.data) == ^client_id and
              fragment("?->>'subject'", t.data) == ^subject,
          distinct: true,
          select: t.family_id
      )

    Enum.each(families, &(:ok = revoke_family(&1)))
  end

  @doc """
  Deletes every refresh token the sessions `sids` signed in to, whichever its client (D-64). No
  family marker is kept: the session's own marker (`Ehos.SignIn.sign_out/1`) refuses any token
  issued for it later, and a rotation needs the parent this deletes.
  """
  @spec delete_sessions([String.t()]) :: :ok
  def delete_sessions(sids) do
    _ =
      Repo.delete_all(
        from t in RefreshToken, where: fragment("?->'claims'->>'sid'", t.data) in ^sids
      )

    :ok
  end

  @doc "The client a family of refresh tokens was issued to, while any of its rows is kept."
  @spec client_of(String.t()) :: String.t() | nil
  def client_of(family) do
    Repo.one(
      from t in RefreshToken,
        where: t.family_id == ^family,
        limit: 1,
        select: fragment("?->>'client_id'", t.data)
    )
  end

  @impl true
  def insert(%{family_id: family} = entry) do
    transact(fn ->
      lock_family(family)

      cond do
        revoked?(family) -> {:error, :family_revoked}
        conflicts?(entry) -> {:error, :conflict}
        true -> insert!(entry)
      end
    end)
  end

  @impl true
  def get(hash) do
    case Repo.get(RefreshToken, hash) do
      %RefreshToken{} = row -> {:ok, entry(row)}
      nil -> :error
    end
  end

  @impl true
  def rotate(parent_hash, child, successor, opts) do
    now = Keyword.fetch!(opts, :now)

    transact(fn ->
      lock_family(child.family_id)
      rotate_parent(parent_hash, child, successor, now)
    end)
  end

  defp rotate_parent(parent_hash, child, successor, now) do
    parent = from t in RefreshToken, where: t.token_hash == ^parent_hash, lock: "FOR UPDATE"

    case Repo.one(parent) do
      nil -> if revoked?(child.family_id), do: {:error, :family_revoked}, else: :error
      %RefreshToken{} = row -> rotate_locked(entry(row), child, successor, now)
    end
  end

  defp rotate_locked(parent, child, successor, now) do
    cond do
      parent.consumed -> {:reuse, parent}
      revoked?(parent.family_id) -> {:error, :family_revoked}
      parent.expires_at <= now -> {:error, :expired}
      not valid_child?(parent, child, successor, now) -> {:error, :invalid_rotation}
      taken?(child) -> {:error, :token_conflict}
      # The contract: a generation already taken is the family's corruption, revoked for good.
      generation_taken?(child) -> revoke_corrupted(child.family_id)
      true -> consume_and_insert!(parent, child, successor, now)
    end
  end

  @impl true
  def revoke_family(family) do
    transact(fn ->
      lock_family(family)
      _ = Repo.insert!(%RevokedFamily{family_id: family}, on_conflict: :nothing)
      _ = Repo.delete_all(from t in RefreshToken, where: t.family_id == ^family)
      :ok
    end)
  end

  defp consume_and_insert!(parent, child, successor, now) do
    {1, _} =
      Repo.update_all(from(t in RefreshToken, where: t.token_hash == ^parent.token_hash),
        set: [consumed: true, consumed_at: now, successor: successor]
      )

    :ok = insert!(child)
    {:ok, %{parent | consumed: true, consumed_at: now, successor: successor}, child}
  end

  # EHOS rotates strictly: the child follows its parent in the same family, and the successor is
  # the tombstone, never a bundle holding a live token.
  defp valid_child?(parent, child, successor, now) do
    child.family_id == parent.family_id and child.generation == parent.generation + 1 and
      child.token_hash != parent.token_hash and child.consumed == false and
      child.expires_at > now and successor == %{retry_until: now, recoverable: false}
  end

  defp insert!(entry) do
    _ =
      Repo.insert!(%RefreshToken{
        token_hash: entry.token_hash,
        family_id: entry.family_id,
        generation: entry.generation,
        data: entry.data,
        expires_at: entry.expires_at,
        consumed: false,
        issued_at: DateTime.truncate(Clock.current().utc_now(), :second)
      })

    :ok
  end

  defp taken?(%{token_hash: hash}),
    do: Repo.exists?(from t in RefreshToken, where: t.token_hash == ^hash)

  defp generation_taken?(%{family_id: family, generation: generation}),
    do:
      Repo.exists?(
        from t in RefreshToken, where: t.family_id == ^family and t.generation == ^generation
      )

  defp revoke_corrupted(family) do
    :ok = revoke_family(family)
    {:error, :family_integrity_error}
  end

  defp conflicts?(%{token_hash: hash, family_id: family, generation: generation}) do
    Repo.exists?(
      from t in RefreshToken,
        where: t.token_hash == ^hash or (t.family_id == ^family and t.generation == ^generation)
    )
  end

  defp revoked?(family), do: Repo.exists?(from f in RevokedFamily, where: f.family_id == ^family)

  defp lock_family(family) do
    _ =
      Repo.query!("SELECT pg_advisory_xact_lock(hashtext('sign_in_family'), hashtext($1))", [
        family
      ])

    :ok
  end

  defp now, do: Clock.unix_now()

  defp transact(fun) do
    {:ok, result} = Repo.transact(fn -> {:ok, fun.()} end)
    result
  end

  defp entry(%RefreshToken{} = row) do
    %{
      token_hash: row.token_hash,
      family_id: row.family_id,
      generation: row.generation,
      data: read(row.data, @data_keys),
      expires_at: row.expires_at,
      consumed: row.consumed,
      consumed_at: row.consumed_at,
      successor: row.successor && read(row.successor, @successor_keys)
    }
  end

  defp read(stored, keys),
    do: Map.new(stored, fn {key, value} -> {Map.fetch!(keys, key), value} end)
end
