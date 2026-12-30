defmodule Ehos.Licensing.Answer do
  @moduledoc """
  Keeps what the license server sends (D-212, `docs/licensing-protocol.md`): the license a
  registration brings, and the answer to a report, in the protocol's order: the statements that
  revoke a key first, then the revoked licenses, then the licenses. Each is checked as a license
  installed from a file is, and each write raises the version, so every node learns of it. The
  answer's state of the Enterprise request is kept beside them (D-251); it turns nothing on or
  off, so it raises no version. A state out of bounds leaves the one kept as it is. So does an
  answer to a report sent no later than the report whose answer set it, since two reports can
  overlap.

  A statement or a license that does not pass its check is left out, and the rest is kept: a
  revocation can only turn a feature off, and a license the installation refuses changes nothing.
  """

  require Logger

  alias Ehos.Licensing.{KeyRevocation, License, Node, Queue, Release, Store}
  alias Ehos.Repo

  @typedoc """
  What an answer changed: the licenses kept that the installation did not hold as they are, the
  keys and licenses revoked anew, and how many tokens it refused.
  """
  @type summary :: %{
          kept: [License.t()],
          revoked_kids: [String.t()],
          revoked_jtis: [String.t()],
          refused: non_neg_integer()
        }

  @doc """
  Keeps the answer to a report sent at `sent` to the license server at `server`, `answer`
  (`t:Ehos.Licensing.Client.answer/0`), at `now`. Its licenses count as from a report's answer
  (D-254) only when `server` is the address every license's `iss` names.
  """
  @spec keep(Ehos.Licensing.Client.answer(), String.t(), integer(), integer()) :: summary()
  def keep(answer, server, sent, now) do
    {:ok, summary} =
      Repo.transact(fn ->
        :ok = Store.lock()
        version = Store.version()
        {kids, refused_statements} = revoked_kids(answer.revoked_keys)
        jtis = revoked_jtis(answer.revoked_licenses)
        summary = licenses(answer.licenses, nil, now, server == License.issuer())
        :ok = enterprise_state(answer.enterprise_request, sent)
        :ok = Store.received(version, :report)

        {:ok,
         %{
           summary
           | revoked_kids: kids,
             revoked_jtis: jtis,
             refused: summary.refused + refused_statements
         }}
      end)

    summary
  end

  @doc """
  Keeps the licenses `tokens` at `now`, each checked as one installed from a file is, as the
  principal `kept_by` keeps them (`nil` for the license server's answer), and drops the stored
  ones they make unneeded. `from_report` is `true` when they came in the answer to a report from
  the address their `iss` names (D-254). Run in a transaction, after
  `Ehos.Licensing.Store.lock/0`.
  """
  @spec licenses([String.t()], Ecto.UUID.t() | nil, integer(), boolean()) :: summary()
  def licenses(tokens, kept_by, now, from_report) do
    keys = Release.current().keys()
    sub = Store.identity().kid

    context =
      keys
      |> Node.context(sub, Store.revocations(), now)
      |> Map.merge(%{margin: 0, from_report: from_report})

    rows = Store.licenses()
    {verified, refused} = verified(tokens, context)
    {verified, narrower} = Enum.split_with(verified, &(not narrower?(&1, rows)))
    {stored, refused_stored} = Node.checked(Node.context(keys, sub, Store.revocations(), now))
    held = Queue.held(verified ++ stored, now)
    held_jtis = Enum.map(held, & &1.jti)
    stored_tokens = Map.new(rows, &{&1.token, &1.from_report})

    # A license held already, token for token, is not written again: an answer that brings nothing
    # new raises no version. One stored as from no report's answer is written again when a report's
    # answer brings it, so D-254's rules hold it; the reverse never downgrades a row.
    kept =
      verified
      |> Enum.filter(&(&1.jti in held_jtis and new?(stored_tokens, &1.token, from_report)))
      |> Enum.uniq_by(& &1.jti)

    # A license kept keeps its jti, even where its row held a token now refused, as one signed
    # by a key revoked since.
    dropped =
      ((Enum.map(stored, & &1.jti) -- held_jtis) ++ refused_stored) -- Enum.map(kept, & &1.jti)

    :ok = written(kept, Enum.uniq(dropped), kept_by, from_report)
    %{kept: kept, revoked_kids: [], revoked_jtis: [], refused: refused + length(narrower)}
  end

  # D-269: a license signed again under a jti the installation stores only gains names; a
  # narrower one is the answer to a report sent before the one that brought the wider token, since
  # two reports can overlap, and the license server narrows a license only by revoking it (D-212).
  defp narrower?(license, rows) do
    case Enum.find(rows, &(&1.jti == license.jti)) do
      nil ->
        false

      row ->
        narrower = row.features -- license.features != []

        if narrower,
          do:
            Logger.warning(
              "Kept license #{license.jti} as held: a token of it names fewer features"
            )

        narrower
    end
  end

  defp new?(stored_tokens, token, from_report) do
    case Map.fetch(stored_tokens, token) do
      {:ok, stored_from_report} -> from_report and not stored_from_report
      :error -> true
    end
  end

  defp enterprise_state(:out_of_bounds, _sent) do
    Logger.warning("The license server sent the state of an Enterprise request out of bounds")
  end

  defp enterprise_state(state, sent) do
    case Store.enterprise_request() do
      %{state_known_at: known} when is_integer(known) and known >= sent -> :ok
      _older -> Store.enterprise_state_changed(state, sent)
    end
  end

  defp written([], [], _kept_by, _from_report), do: :ok
  defp written([], dropped, _kept_by, _from_report), do: Store.drop(dropped)

  defp written(kept, dropped, kept_by, from_report),
    do: Enum.each(kept, &(:ok = Store.put(&1, dropped, kept_by, from_report)))

  defp verified(tokens, context) do
    Enum.reduce(tokens, {[], 0}, fn token, {verified, refused} ->
      case License.verify(token, context) do
        {:ok, license} ->
          {[license | verified], refused}

        {:error, reason} ->
          Logger.warning("The license server sent a license EHOS refused: #{reason}")
          {verified, refused + 1}
      end
    end)
  end

  defp revoked_kids(statements) do
    keys = Release.current().keys()
    known = MapSet.union(keys.revoked_kids, Store.revocations().kids)
    context = %{keys: keys.keys, revoked_kids: known}

    Enum.reduce(statements, {[], 0}, fn statement, {kids, refused} ->
      case KeyRevocation.verify(statement, context) do
        {:ok, kid} -> {revoked(:kid, kid, nil, known, kids), refused}
        {:error, reason} -> {kids, refused_statement(reason, refused)}
      end
    end)
  end

  defp refused_statement(reason, refused) do
    Logger.warning("The license server sent a key's revocation EHOS refused: #{reason}")
    refused + 1
  end

  defp revoked_jtis(revoked) do
    known = Store.revocations().jtis

    Enum.reduce(revoked, [], fn %{jti: jti, exp: exp}, jtis ->
      revoked(:jti, jti, exp, known, jtis)
    end)
  end

  # Only what is new is written, so an answer that repeats a revocation raises no version.
  defp revoked(kind, value, exp, known, acc) do
    if MapSet.member?(known, value) or value in acc do
      acc
    else
      :ok = Store.revoke(kind, value, exp)
      [value | acc]
    end
  end
end
