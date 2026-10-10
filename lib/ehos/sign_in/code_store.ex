defmodule Ehos.SignIn.CodeStore do
  @moduledoc """
  attesto's store of authorization codes, on EHOS's table `sign_in_codes` (D-64), with the reuse
  tracking `Attesto.CodeStore` makes optional.

  A row is keyed by the code's hash; the code itself is never stored. `take/1` spends a code in
  one statement, by clearing its context, so two redemptions of one code cannot both get it, and
  a code is spent even when its redemption then fails. Once a redemption has completed,
  `mark_consumed/2` keeps what it issued, so a code presented again is reported as reused, with
  the refresh family to revoke (RFC 9700 §4.14).

  `take/1` is one statement, and joins any transaction it is called in: one that then rolls back
  would unspend the code it spent. The token endpoint therefore redeems a code outside any
  transaction.

  Rows are removed at least ten minutes after their code expired, by `prune/0`, which
  `Ehos.SignIn.Pruner` calls on a schedule: after expiry a code is refused anyway, and its reuse
  no longer revokes anything.
  """

  @behaviour Attesto.CodeStore

  import Ecto.Query

  alias Ehos.Repo
  alias Ehos.SignIn.Code

  @kept_after_expiry_seconds 600

  # What attesto keeps of a code (Attesto.CodeStore, *Record shape*) and of its redemption, by the
  # names JSON stores them under. Read back by this list alone, so no other key becomes an atom.
  @data_keys Map.new(
               ~w(client_id redirect_uri code_challenge subject scope resource dpop_jkt family_id claims)a,
               &{Atom.to_string(&1), &1}
             )
  @meta_keys Map.new(~w(family_id subject)a, &{Atom.to_string(&1), &1})

  @doc "Removes the rows of codes that expired more than ten minutes ago."
  @spec prune() :: :ok
  def prune do
    # Rows another pass or a redemption holds are left for the next prune, so the two never wait
    # on each other.
    kept = System.os_time(:second) - @kept_after_expiry_seconds

    _ =
      Repo.query!(
        "DELETE FROM sign_in_codes WHERE code_hash IN " <>
          "(SELECT code_hash FROM sign_in_codes WHERE expires_at < $1 FOR UPDATE SKIP LOCKED)",
        [kept]
      )

    :ok
  end

  @doc "Spends every code not yet exchanged that the sessions `sids` were issued (D-64)."
  @spec spend_sessions([String.t()]) :: :ok
  def spend_sessions(sids) do
    _ =
      Repo.update_all(
        from(c in Code, where: fragment("?->'claims'->>'sid'", c.data) in ^sids),
        set: [data: nil]
      )

    :ok
  end

  @doc """
  Spends every code not yet exchanged that was issued to `client_id` for the person `subject`, as
  `spend_sessions/1` spends a session's: the terminal's codes name no session (D-89), so a password
  changed spends them here.
  """
  @spec spend_subject(String.t(), String.t()) :: :ok
  def spend_subject(client_id, subject) do
    _ =
      Repo.update_all(
        from(c in Code,
          where:
            fragment("?->>'client_id'", c.data) == ^client_id and
              fragment("?->>'subject'", c.data) == ^subject
        ),
        set: [data: nil]
      )

    :ok
  end

  @impl true
  def put(%{code_hash: hash, data: data, expires_at: expires_at}) do
    _ = Repo.insert!(%Code{code_hash: hash, data: data, expires_at: expires_at})
    :ok
  end

  @impl true
  def take(hash) do
    # One statement that clears the row and returns what it held: RETURNING alone would return the
    # cleared value, so the old one is read, locked, in the same statement.
    spend =
      Repo.query!(
        "UPDATE sign_in_codes AS c SET data = NULL " <>
          "FROM (SELECT code_hash, data FROM sign_in_codes " <>
          "WHERE code_hash = $1 AND data IS NOT NULL FOR UPDATE) AS old " <>
          "WHERE c.code_hash = old.code_hash RETURNING old.data, c.expires_at",
        [hash]
      )

    case spend.rows do
      [[data, expires_at]] ->
        {:ok, %{code_hash: hash, data: read(data, @data_keys), expires_at: expires_at}}

      [] ->
        case Repo.one(from c in Code, where: c.code_hash == ^hash, select: c.consumed_meta) do
          %{} = meta -> {:error, :consumed, read(meta, @meta_keys)}
          # Never issued, or spent by a redemption that did not complete.
          nil -> :error
        end
    end
  end

  @impl true
  def mark_consumed(hash, meta) do
    _ = Repo.update_all(from(c in Code, where: c.code_hash == ^hash), set: [consumed_meta: meta])
    :ok
  end

  defp read(stored, keys),
    do: Map.new(stored, fn {key, value} -> {Map.fetch!(keys, key), value} end)
end
