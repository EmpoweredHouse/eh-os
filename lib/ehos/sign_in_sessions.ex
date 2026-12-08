defmodule Ehos.SignInSessions do
  @moduledoc """
  What sign-in keeps of the sign-ins it made, and what ends them (D-64, D-89): the sessions at
  EHOS that ended (`EndedSession`), the authorization codes (`Code`), the refresh tokens
  (`RefreshToken`) and the refresh families revoked (`RevokedFamily`), with the locks that order
  ending one against using it.

  It sits below `Ehos.Accounts`, which ends a person's sign-ins when their password, their e-mail
  or their access changes, and `Ehos.SignIn`, the protocol, keeps its rows here through
  `Ehos.SignIn.CodeStore` and `Ehos.SignIn.RefreshStore`. Every function here runs inside the
  caller's transaction or opens its own, as its doc says; none checks who asks.
  """

  use Boundary,
    deps: [Ehos.Clock, Ehos.Repo],
    exports: [Code, EndedSession, RefreshToken, RevokedFamily]

  import Ecto.Query, only: [dynamic: 1, dynamic: 2, from: 2]

  alias Ehos.Clock
  alias Ehos.Repo
  alias Ehos.SignInSessions.{Code, EndedSession, RefreshToken, RevokedFamily}

  # D-89: the client id of the terminal, `ehosctl`, whose sign-ins name no session at EHOS; the
  # one place it is written, which Ehos.SignIn.Client.terminal_id/0 answers.
  @terminal "ehosctl"
  # D-214: the MCP Inspector's built-in client, a program on the person's computer as well.
  @inspector "mcp-inspector"

  @doc "The client id of the terminal (D-89), whose sign-ins no session at EHOS names."
  @spec terminal_client_id() :: String.t()
  def terminal_client_id, do: @terminal

  @doc """
  The client id of the MCP Inspector's built-in client (D-214), whose sign-ins no session at EHOS
  names either; Ehos.SignIn.Client.inspector_id/0 answers it.
  """
  @spec inspector_client_id() :: String.t()
  def inspector_client_id, do: @inspector

  @doc """
  The built-in clients that sign in from a program on the person's computer: the terminal's and
  the MCP Inspector's. A password changed or reset ends their sign-ins, which no session names.
  """
  @spec loopback_client_ids() :: [String.t()]
  def loopback_client_ids, do: [@terminal, @inspector]

  @doc """
  Ends the sessions `sids` at once, as a password change or a disabling ends every one (D-64): in
  one transaction, their locks taken in one order, so that two such ends cannot deadlock. Each is
  kept as ended, its codes not yet exchanged are cut off (`cut_off_codes/1`), and its refresh
  tokens deleted.
  """
  @spec end_sessions([String.t()]) :: :ok
  def end_sessions(sids) when is_list(sids) do
    case sids |> Enum.uniq() |> Enum.sort() do
      [] -> :ok
      sids -> ended(sids)
    end
  end

  defp ended(sids) do
    {:ok, :ok} =
      Repo.transact(fn ->
        Enum.each(sids, &lock_session(&1, :exclusive))
        now = Clock.unix_now()
        ended = for sid <- sids, do: %{sid: sid, ended_at: now}
        _ = Repo.insert_all(EndedSession, ended, on_conflict: :nothing)
        :ok = cut_off_sessions(sids)
        :ok = delete_sessions(sids)
        {:ok, :ok}
      end)

    :ok
  end

  @doc """
  Ends every sign-in of `client_id` for the person `subject`: its codes not yet exchanged are
  cut off first (`cut_off_codes/1`), so one issued just before cannot start a sign-in after, then
  each refresh family is revoked. The terminal's sign-ins name no session (D-89), so a password
  changed or reset ends them here, inside the caller's transaction, under `lock_terminals/2`, which the caller holds: a
  terminal's code exchange then cannot make a new family between the two steps.
  """
  @spec end_subject(String.t(), String.t()) :: :ok
  def end_subject(client_id, subject) do
    :ok = cut_off_subject(client_id, subject)
    revoke_subject(client_id, subject)
  end

  @doc """
  Ends every sign-in of the person `subject` from a listed AI assistant's client (D-214), whose
  `client_id` is an HTTPS address, as a password changed or reset ends the built-in clients'
  (`end_subject/2`). A code such a client has not exchanged yet is refused at its exchange, by the
  mark the caller sets on the person.
  """
  @spec end_listed_subject(String.t()) :: :ok
  def end_listed_subject(subject) do
    Repo.all(
      from t in RefreshToken,
        where:
          fragment("starts_with(?->>'client_id', 'https://')", t.data) and
            fragment("?->>'subject'", t.data) == ^subject,
        distinct: true,
        select: t.family_id
    )
    |> Enum.each(&(:ok = revoke_family(&1)))
  end

  @doc """
  Ends every sign-in of `client_id`, whoever made it, as a client turned off ends them (D-214):
  each refresh family is revoked, each in a transaction of its own, found by the index on the
  token's client. Its codes are left to expire: a client turned off exchanges none, and no index
  finds a code by its client. With `begun_before`, only the families whose first token was issued
  before that moment, to the second, are revoked.
  """
  @spec end_client(String.t(), [{:begun_before, DateTime.t()}]) :: :ok
  def end_client(client_id, opts \\ []) do
    Repo.all(
      from t in RefreshToken,
        where: fragment("?->>'client_id'", t.data) == ^client_id,
        group_by: t.family_id,
        having: ^begun_before(opts[:begun_before]),
        select: t.family_id
    )
    |> Enum.each(&(:ok = revoke_family(&1)))
  end

  defp begun_before(nil), do: dynamic(true)

  defp begun_before(%DateTime{} = at),
    do: dynamic([t], min(t.issued_at) < ^DateTime.truncate(at, :second))

  @doc """
  Cuts off the codes `criteria` select, in one transaction: a live code is deleted, and a claimed
  code, whose redemption has not finished, is flagged revoked, so attesto revokes the refresh
  family that redemption issues. A code whose redemption finished is left: ending its sign-in
  revokes its refresh family. Every criterion given must match: `:subject` and `:client_id` the
  grant's, `:sids` lists the sessions one of which its claims name. Returns how many codes it
  deleted.
  """
  @spec cut_off_codes([{:subject | :client_id, String.t()} | {:sids, [String.t()]}, ...]) ::
          non_neg_integer()
  def cut_off_codes([_ | _] = criteria) do
    {delete, flag} = cut_off_queries(criteria)

    {:ok, deleted} =
      Repo.transact(fn ->
        {deleted, _rows} = Repo.delete_all(delete)
        # A code claimed after the delete began is found here, in a snapshot of its own.
        _flagged = Repo.update_all(flag, [])
        {:ok, deleted}
      end)

    deleted
  end

  @doc false
  # The two statements of cut_off_codes/1, apart so a test can read their plans.
  @spec cut_off_queries(keyword()) :: {Ecto.Query.t(), Ecto.Query.t()}
  def cut_off_queries([_ | _] = criteria) do
    matching = Enum.reduce(criteria, dynamic(true), &matching/2)

    {from(c in Code, where: not is_nil(c.data), where: ^matching),
     from(c in claimed_codes(matching), update: [set: [revoked: true]])}
  end

  @doc """
  The codes claimed whose redemption has not finished, among those `matching` selects: `data` is
  NULL once a redemption claimed the code, and `consumed_meta` holds the redemption once it
  finished (`Code`).
  """
  @spec claimed_codes(Ecto.Query.dynamic_expr()) :: Ecto.Query.t()
  def claimed_codes(matching \\ dynamic(true)) do
    from c in Code,
      where: is_nil(c.data) and is_nil(c.consumed_meta) and not is_nil(c.grant_data),
      where: ^matching
  end

  # The grant is `grant_data`, or `data` on a row a node of the release before wrote. Each
  # expression is the one an index of `sign_in_codes` is made on.
  defp matching({:subject, subject}, conditions),
    do:
      dynamic(
        [c],
        ^conditions and fragment("COALESCE(?, ?)->>'subject'", c.grant_data, c.data) == ^subject
      )

  defp matching({:client_id, client_id}, conditions),
    do:
      dynamic(
        [c],
        ^conditions and
          fragment("COALESCE(?, ?)->>'client_id'", c.grant_data, c.data) == ^client_id
      )

  defp matching({:sids, sids}, conditions),
    do:
      dynamic(
        [c],
        ^conditions and
          fragment("COALESCE(?, ?)->'claims'->>'sid'", c.grant_data, c.data) in ^sids
      )

  @doc """
  Whether the session `sid` has ended, asked inside the transaction that would issue something for
  it, under the lock `end_sessions/1` takes, shared.
  """
  @spec session_ended?(String.t() | nil) :: boolean()
  def session_ended?(sid) when is_binary(sid) do
    :ok = lock_session(sid, :shared)
    Repo.exists?(from e in EndedSession, where: e.sid == ^sid)
  end

  def session_ended?(nil), do: false

  @doc """
  Takes the lock on the person's terminal sign-ins for the transaction: exclusive while they are
  signed out, shared while one is started (D-89).
  """
  @spec lock_terminals(Ecto.UUID.t(), :shared | :exclusive) :: :ok
  def lock_terminals(person_id, mode), do: advisory_lock("sign_in_terminals", person_id, mode)

  @doc """
  Revokes the refresh family `family`: it is kept as revoked, so no token is inserted into it
  again, and its tokens are deleted, in a transaction of its own under the family's lock.
  """
  @spec revoke_family(String.t()) :: :ok
  def revoke_family(family) do
    {:ok, :ok} =
      Repo.transact(fn ->
        :ok = lock_family(family)
        _ = Repo.insert!(%RevokedFamily{family_id: family}, on_conflict: :nothing)
        _ = Repo.delete_all(from t in RefreshToken, where: t.family_id == ^family)
        {:ok, :ok}
      end)

    :ok
  end

  @doc """
  Whether the sign-in kept as the refresh family `family` still lives: it holds a token not yet
  rotated away that has not expired. A family revoked, ended with its session, or past its last
  token's lifetime holds none (D-214).
  """
  @spec family_live?(String.t()) :: boolean()
  def family_live?(family) when is_binary(family) do
    now = Clock.unix_now()

    Repo.exists?(
      from t in RefreshToken,
        where: t.family_id == ^family and not t.consumed and t.expires_at > ^now
    )
  end

  @doc "Takes the lock on the refresh family `family` for the transaction."
  @spec lock_family(String.t()) :: :ok
  def lock_family(family), do: advisory_lock("sign_in_family", family, :exclusive)

  # D-64: every code not yet exchanged that the sessions `sids` were issued.
  defp cut_off_sessions(sids) do
    _cut_off = cut_off_codes(sids: sids)
    :ok
  end

  defp cut_off_subject(client_id, subject) do
    _cut_off = cut_off_codes(subject: subject, client_id: client_id)
    :ok
  end

  defp revoke_subject(client_id, subject) do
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

  # D-64: no family marker is kept: the session's own marker refuses any token issued for it later,
  # and a rotation needs the parent this deletes.
  defp delete_sessions(sids) do
    _ =
      Repo.delete_all(
        from t in RefreshToken, where: fragment("?->'claims'->>'sid'", t.data) in ^sids
      )

    :ok
  end

  defp lock_session(sid, mode), do: advisory_lock("sign_in_sid", sid, mode)

  # A transaction's advisory lock on `key` in `namespace`, exclusive or shared.
  defp advisory_lock(namespace, key, :exclusive) do
    _ = Repo.query!("SELECT pg_advisory_xact_lock(hashtext($1), hashtext($2))", [namespace, key])
    :ok
  end

  defp advisory_lock(namespace, key, :shared) do
    _ =
      Repo.query!("SELECT pg_advisory_xact_lock_shared(hashtext($1), hashtext($2))", [
        namespace,
        key
      ])

    :ok
  end
end
