defmodule Ehos.Licensing.Store do
  @moduledoc """
  What the installation keeps of its licenses in its database (D-212): its key pair, the licenses
  it holds, what its answers and its release revoked, when each Enterprise feature and Enterprise
  itself last stopped (D-247), and the version every write raises in the same transaction, which a
  node reads to learn cheaply whether anything changed; and its calls to the license server: the
  registration it started, its report, and its Enterprise request (D-251).
  """

  import Ecto.Query, only: [from: 2]

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Audit
  alias Ehos.Clock

  alias Ehos.Licensing.{
    EnterpriseRequest,
    Feature,
    Features,
    InstallationKey,
    Keys,
    License,
    PendingRegistration,
    Queue,
    Release,
    ReportState,
    Revocation,
    StoredEnterpriseRequest,
    StoredLicense,
    WarningClose,
    WarningMail
  }

  alias Ehos.Repo

  @typedoc "The installation's identity: its identifier and its private key."
  @type identity :: %{kid: String.t(), jwk: JOSE.JWK.t()}

  @doc """
  The installation's key pair, made the first time it is asked for. Nodes that ask together make
  one: the first insert wins, and every node reads it. `opts` go to each query, as `timeout:`.
  """
  @spec identity(keyword()) :: identity()
  def identity(opts \\ []) do
    key = Repo.get(InstallationKey, true, opts) || inserted_key(opts)
    %{kid: key.kid, jwk: JOSE.JWK.from_map(key.private_jwk)}
  end

  defp inserted_key(opts) do
    jwk = JOSE.JWK.generate_key({:okp, :Ed25519})
    {_modules, private} = JOSE.JWK.to_map(jwk)

    # One row: of two nodes starting together, one inserts and both read it.
    {_count, _rows} =
      Repo.insert_all(
        InstallationKey,
        [%{id: true, kid: JOSE.JWK.thumbprint(jwk), private_jwk: private}],
        Keyword.merge(opts, on_conflict: :nothing, conflict_target: [:id])
      )

    Repo.get!(InstallationKey, true, opts)
  end

  @doc """
  The version, which every write of licenses or revocations raises. `opts` go to the query, as
  `timeout:`.
  """
  @spec version(keyword()) :: non_neg_integer()
  def version(opts \\ []), do: Repo.one!(from(v in "licensing_version", select: v.version), opts)

  @doc """
  What the installation knows of Enterprise's ends at `now` (`t:Ehos.Licensing.Queue.ends/0`): the
  ends written when a license was revoked or dropped, and the end of each EE license still stored
  that ended by time or whose revocation is stored, as `ended_at/3` gives it. A stored license
  that ended counts before its row goes, so no end waits for a write. `opts` go to each query,
  as `timeout:`.
  """
  @spec ends(integer(), keyword()) :: Queue.ends()
  def ends(now, opts \\ []) do
    enterprise = Repo.one!(from(v in "licensing_version", select: v.ee_ended_at), opts)

    features =
      Repo.all(from(e in "licensing_feature_ends", select: {e.name, e.ended_at}), opts)
      |> Map.new()

    stored = Repo.all(from(l in StoredLicense, where: l.edition == "ee"), opts)
    known = known()
    revoked = revoked_at(stored, opts)

    stored
    |> Enum.map(&{&1, ended_at(&1, revoked, nil)})
    |> Enum.filter(fn {_stored, ended} -> ended != nil and ended <= now end)
    |> Enum.reduce(%{enterprise: enterprise, features: features}, &later_end(&1, &2, known))
  end

  @doc """
  When the stored EE license `stored` stopped turning its features on, or `nil` if it never
  started: its `exp`, the moment the installation stored the revocation of its `jti` or its
  `kid` (`revoked`, by `{kind, value}`), or `now` when it goes now, whichever came
  first. `now` is `nil` for a license that does not go: one still running then answers its `exp`.
  A license whose end comes before its `nbf` answers `nil`: it never turned anything on.
  """
  @spec ended_at(StoredLicense.t(), %{{String.t(), String.t()} => integer()}, integer() | nil) ::
          integer() | nil
  def ended_at(%StoredLicense{} = stored, revoked, now) do
    ended =
      Enum.min([
        stored.exp,
        revoked[{"jti", stored.jti}] || stored.exp,
        revoked[{"kid", stored.kid}] || stored.exp,
        now || stored.exp
      ])

    if stored.edition == "ee" and stored.nbf <= ended, do: ended, else: nil
  end

  # When the installation stored each revocation of a license among `stored` or of its key, by
  # `{kind, value}`, in Unix seconds: only those rows, by the unique index of revocations.
  defp revoked_at(stored, opts \\ [])
  defp revoked_at([], _opts), do: %{}

  defp revoked_at(stored, opts) do
    jtis = Enum.map(stored, & &1.jti)
    kids = stored |> Enum.map(& &1.kid) |> Enum.uniq()

    from(r in Revocation,
      where: (r.kind == "jti" and r.value in ^jtis) or (r.kind == "kid" and r.value in ^kids),
      select: {r.kind, r.value, r.inserted_at}
    )
    |> Repo.all(opts)
    |> Map.new(fn {kind, value, at} -> {{kind, value}, DateTime.to_unix(at)} end)
  end

  # Only the features this release knows, as `ended/3` writes them.
  defp later_end({stored, ended}, ends, known) do
    features =
      stored.features
      |> Enum.filter(&MapSet.member?(known, &1))
      |> Enum.reduce(ends.features, fn name, features ->
        Map.update(features, name, ended, &max(&1, ended))
      end)

    %{enterprise: max_end(ends.enterprise, ended), features: features}
  end

  defp max_end(nil, ended), do: ended
  defp max_end(known, ended), do: max(known, ended)

  @doc """
  Locks the version's row until the transaction ends, so two installs decide one after the other
  on what the other kept.
  """
  @spec lock() :: :ok
  def lock do
    _version = Repo.one!(from v in "licensing_version", select: v.version, lock: "FOR UPDATE")
    :ok
  end

  @doc """
  The licenses the installation holds, as they were stored. `opts` go to the query, as
  `timeout:`.
  """
  @spec licenses(keyword()) :: [StoredLicense.t()]
  def licenses(opts \\ []), do: Repo.all(from(l in StoredLicense, order_by: l.jti), opts)

  @doc """
  The `kid`s and `jti`s the installation recorded as revoked: by an answer, or by the release
  when a node first found them covering a stored license (`release_revocations/2`). `opts` go to
  the query, as `timeout:`.
  """
  @spec revocations(keyword()) :: %{kids: MapSet.t(String.t()), jtis: MapSet.t(String.t())}
  def revocations(opts \\ []) do
    rows = Repo.all(from(r in Revocation, select: {r.kind, r.value}), opts)

    %{
      kids: for({"kid", kid} <- rows, into: MapSet.new(), do: kid),
      jtis: for({"jti", jti} <- rows, into: MapSet.new(), do: jti)
    }
  end

  @doc """
  Keeps `license`, installed by the principal `installed_by` (`nil` for one the license server
  sent), and whether `from_report`, in the answer to a report from the address its `iss` names
  (D-254); drops the stored licenses whose
  `jti`s are in `dropped`, and raises the version. Run in the transaction of the decision, after
  `lock/0`. A license stored already under the same `jti` takes the new token.
  """
  @spec put(License.t(), [String.t()], Ecto.UUID.t() | nil, boolean()) :: :ok
  def put(%License{} = license, dropped, installed_by, from_report) do
    {_count, _rows} =
      Repo.insert_all(
        StoredLicense,
        [
          %{
            jti: license.jti,
            token: license.token,
            edition: Atom.to_string(license.edition),
            iat: license.iat,
            nbf: license.nbf,
            exp: license.exp,
            kid: license.kid,
            features: license.features,
            installed_by_id: installed_by,
            from_report: from_report
          }
        ],
        # The same license signed again, by a recovery key after a key is revoked or by the
        # license server with the names its list gained (D-269), replaces the token signed
        # before, where it came from, and the key that signed it: a revocation of that key ends
        # it, not one of the key before. Every claim the row keeps follows the token, so what the
        # store reads and the database traces (D-266) is what the node enforces.
        on_conflict:
          {:replace, [:token, :from_report, :kid, :edition, :iat, :nbf, :exp, :features]},
        conflict_target: [:jti]
      )

    # Only what the queue dropped: a stored license this node cannot check, as one signed with a
    # key only a newer release knows, stays for the node that can.
    :ok = deleted(dropped)
    raised()
  end

  @doc """
  Drops the stored licenses whose `jti`s are `dropped`, and raises the version. Run in the
  transaction of the decision, after `lock/0`.
  """
  @spec drop([String.t()]) :: :ok
  def drop(dropped) do
    :ok = deleted(dropped)
    raised()
  end

  # D-247: a license is deleted only in the transaction that writes the ends of what it turned on.
  defp deleted([]), do: :ok

  defp deleted(jtis) do
    stored = Repo.all(from l in StoredLicense, where: l.jti in ^jtis)
    :ok = ended(stored, revoked_at(stored), Clock.unix_now())
    {_count, _rows} = Repo.delete_all(from l in StoredLicense, where: l.jti in ^jtis)
    :ok
  end

  # Writes, for each EE license of `stored` that goes now, when each feature it names that the
  # release knows stopped, and when Enterprise did, each raised to the later of the two ends.
  defp known, do: MapSet.new(Release.current().features(), &Feature.name/1)

  defp ended(stored, revoked, now) do
    ends = for license <- stored, ended = ended_at(license, revoked, now), do: {license, ended}
    write_ends(ends, feature_rows(ends))
  end

  # For each feature this release knows among `ends`' licenses, the latest end.
  defp feature_rows(ends) do
    known = known()

    for {license, ended} <- ends,
        name <- license.features,
        MapSet.member?(known, name),
        reduce: %{} do
      rows -> Map.update(rows, name, ended, &max(&1, ended))
    end
  end

  defp write_ends(ends, rows) do
    {_count, _rows} =
      Repo.insert_all(
        "licensing_feature_ends",
        Enum.map(rows, fn {name, ended} -> %{name: name, ended_at: ended} end),
        on_conflict:
          from(e in "licensing_feature_ends",
            update: [set: [ended_at: fragment("GREATEST(?, EXCLUDED.ended_at)", e.ended_at)]]
          ),
        conflict_target: [:name]
      )

    case ends do
      [] -> :ok
      ends -> enterprise_ended(ends |> Enum.map(&elem(&1, 1)) |> Enum.max())
    end
  end

  defp enterprise_ended(ended) do
    {1, _rows} =
      Repo.update_all(
        from(v in "licensing_version",
          update: [set: [ee_ended_at: fragment("GREATEST(?, ?)", v.ee_ended_at, ^ended)]]
        ),
        []
      )

    :ok
  end

  @doc """
  Writes the ends of the stored EE licenses that ended by time at `now` (D-247): for each feature
  this release knows, and for Enterprise, an end not yet written, or later than the one written;
  and raises the version when it wrote one, so every node reloads. Run in the transaction of the
  warnings loop, under `lock_warnings/0`; a license that ended stays stored until a write drops it.
  """
  @spec write_ends_by_time(integer()) :: :ok
  def write_ends_by_time(now) do
    stored = Repo.all(from l in StoredLicense, where: l.edition == "ee" and l.exp <= ^now)
    revoked = revoked_at(stored)

    ends =
      for license <- stored,
          ended = ended_at(license, revoked, nil),
          ended <= now,
          do: {license, ended}

    written = Repo.one!(from(v in "licensing_version", select: v.ee_ended_at))

    features =
      Repo.all(from(e in "licensing_feature_ends", select: {e.name, e.ended_at})) |> Map.new()

    rows =
      for {name, ended} <- feature_rows(ends),
          later?(features[name], ended),
          into: %{},
          do: {name, ended}

    latest = ends |> Enum.map(&elem(&1, 1)) |> Enum.max(fn -> nil end)

    if rows == %{} and not later?(written, latest) do
      :ok
    else
      # The version row first, as a decision takes it (`lock/0`), before the rows of the features'
      # ends: in the other order, a decision that drops a license naming the same feature waits
      # for this transaction while this one waits for it.
      :ok = lock()
      :ok = write_ends(ends, rows)
      :ok = raised()

      governance_decision("license.end", %{
        "features" => rows |> Map.keys() |> Enum.sort(),
        "ended_at" => latest
      })
    end
  end

  defp later?(_written, nil), do: false
  defp later?(nil, _ended), do: true
  defp later?(written, ended), do: ended > written

  @doc """
  Takes, until the transaction ends, the warnings loop's own lock (D-247): one node at a time
  writes the ends and claims the messages.
  """
  @spec lock_warnings() :: :ok
  def lock_warnings do
    %{rows: [[_void]]} =
      Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [
        "ehos.licensing.warnings"
      ])

    :ok
  end

  @doc "The warning the person `person_id` last closed, or `nil`."
  @spec warning_closed(Ecto.UUID.t()) :: WarningClose.t() | nil
  def warning_closed(person_id), do: Repo.get(WarningClose, person_id)

  @doc "Keeps `warning` as the one the person `person_id` last closed, at `now`."
  @spec close_warning(Ecto.UUID.t(), Queue.warning(), integer()) :: :ok
  def close_warning(person_id, warning, now) do
    row = %{
      person_id: person_id,
      ends_at: warning.ends_at,
      threshold: warning.threshold,
      features: warning.features,
      closed_at: now
    }

    {1, _rows} =
      Repo.insert_all(WarningClose, [row],
        on_conflict: {:replace, [:ends_at, :threshold, :features, :closed_at]},
        conflict_target: [:person_id]
      )

    :ok
  end

  @doc """
  Adds a message of `warning`, at its `threshold`, for each person of `person_ids` that has none.
  Run under `lock_warnings/0`; an insert that finds the message there already adds nothing, so a
  message is made once whatever runs the loop.
  """
  @spec add_warning_mails([Ecto.UUID.t()], Queue.warning(), WarningMail.threshold()) :: :ok
  def add_warning_mails([], _warning, _threshold), do: :ok

  def add_warning_mails(person_ids, warning, threshold) do
    rows =
      for id <- person_ids do
        %{
          person_id: id,
          ends_at: warning.ends_at,
          threshold: threshold,
          features: warning.features
        }
      end

    {_count, _rows} =
      Repo.insert_all(WarningMail, rows,
        on_conflict: :nothing,
        conflict_target: [:person_id, :ends_at, :threshold, :features]
      )

    :ok
  end

  @doc """
  Claims at `now` each message of `warning` at `threshold` not yet sent: one never claimed, or
  one claimed at least `reclaim` seconds before and tried fewer than `tries` times. Each claim
  counts as a try. One `update_all` decides it, so two loops never claim one message together.
  """
  @spec claim_warning_mails(Queue.warning(), WarningMail.threshold(), integer(), keyword()) ::
          [WarningMail.t()]
  def claim_warning_mails(warning, threshold, now, limits) do
    due = now - Keyword.fetch!(limits, :reclaim)
    tries = Keyword.fetch!(limits, :tries)

    {_count, claimed} =
      Repo.update_all(
        from(m in WarningMail,
          where:
            m.ends_at == ^warning.ends_at and m.threshold == ^threshold and
              m.features == ^warning.features and is_nil(m.sent_at) and m.tries < ^tries and
              (is_nil(m.claimed_at) or m.claimed_at <= ^due),
          select: m
        ),
        set: [claimed_at: now],
        inc: [tries: 1]
      )

    claimed
  end

  @doc "Marks the message `id` sent at `now`."
  @spec warning_mail_sent(Ecto.UUID.t(), integer()) :: :ok
  def warning_mail_sent(id, now) do
    {1, _rows} = Repo.update_all(from(m in WarningMail, where: m.id == ^id), set: [sent_at: now])
    :ok
  end

  @doc """
  Records that the key `kid`, or the license `jti`, is revoked, deletes a revoked license, and
  raises the version. `exp` is a revoked EE license's end, `nil` otherwise. The stored EE licenses
  it ends write when their features stopped, now (D-247); a license signed by a revoked key stays
  stored, refused, until a later write drops it. Run it in the transaction of a decision that
  records its audit row, as `Ehos.Licensing.Answer.keep/4` does with `received/2`: the database
  traces each change of revocations (D-266).
  """
  @spec revoke(:kid | :jti, String.t(), integer() | nil) :: :ok
  def revoke(kind, value, exp \\ nil) when kind in [:kid, :jti] and is_binary(value) do
    {:ok, :ok} =
      Repo.transact(fn ->
        :ok = lock()
        :ok = recorded({Atom.to_string(kind), value, exp}, Clock.unix_now())
        {:ok, raised()}
      end)

    :ok
  end

  @doc """
  Records, as `revoke/3` does, each key and each license that the release's `keys` revoke and
  that covers a stored license with no revocation of its own yet (D-247): the stored licenses it
  ends write when their features stopped, now, the first time a node finds them. Writes nothing
  and raises no version when there is none. `opts` go to the reads and to the transaction, as
  `timeout:`; the transaction waits at most 2 seconds for the version's lock, and fails past it,
  so a node's load does not wait behind a long decision.
  """
  @spec release_revocations(Keys.t(), keyword()) :: :ok
  def release_revocations(%Keys{} = keys, opts \\ []) do
    case unrecorded(keys, opts) do
      [] -> :ok
      _found -> record_release_revocations(keys, opts)
    end
  end

  # Under the lock, again: of two nodes that find the same revocation, the second writes nothing.
  defp record_release_revocations(keys, opts) do
    {:ok, :ok} =
      Repo.transact(
        fn ->
          %{num_rows: _rows} = Repo.query!("SET LOCAL lock_timeout = '2s'")
          :ok = lock()
          now = Clock.unix_now()

          case unrecorded(keys, opts) do
            [] -> {:ok, :ok}
            found -> {:ok, recorded_all(found, now)}
          end
        end,
        opts
      )

    :ok
  end

  defp recorded_all(found, now) do
    Enum.each(found, &(:ok = recorded(&1, now)))
    :ok = raised()

    governance_decision("license.release_revocation", %{
      "kids" => for({"kid", kid, _exp} <- found, do: kid),
      "jtis" => for({"jti", jti, _exp} <- found, do: jti)
    })
  end

  # The release's revocations, as `{kind, value, exp}`, that cover a stored license and that the
  # installation has not recorded. A release that revokes nothing reads nothing.
  defp unrecorded(%Keys{revoked_kids: kids, revoked_jtis: jtis} = keys, opts) do
    if MapSet.size(kids) == 0 and jtis == %{}, do: [], else: stored_unrecorded(keys, opts)
  end

  defp stored_unrecorded(%Keys{revoked_kids: kids, revoked_jtis: jtis}, opts) do
    kid_list = MapSet.to_list(kids)
    jti_list = Map.keys(jtis)

    stored =
      Repo.all(
        from(l in StoredLicense,
          where: l.kid in ^kid_list or l.jti in ^jti_list,
          select: {l.kid, l.jti}
        ),
        opts
      )

    covering = for {kid, _jti} <- stored, MapSet.member?(kids, kid), uniq: true, do: {"kid", kid}
    covering = covering ++ for {_kid, jti} <- stored, Map.has_key?(jtis, jti), do: {"jti", jti}
    known = covering |> recorded_of(opts) |> MapSet.new()

    for {kind, value} = revocation <- covering,
        not MapSet.member?(known, revocation),
        do: {kind, value, if(kind == "jti", do: Map.fetch!(jtis, value))}
  end

  # Which of `revocations`, as `{kind, value}`, the installation has recorded: only those rows.
  defp recorded_of([], _opts), do: []

  defp recorded_of(revocations, opts) do
    values = revocations |> Enum.map(&elem(&1, 1)) |> Enum.uniq()

    # The kind first, so the primary key, (kind, value), serves the query.
    from(r in Revocation,
      where: r.kind in ["kid", "jti"] and r.value in ^values,
      select: {r.kind, r.value}
    )
    |> Repo.all(opts)
    |> Enum.filter(&(&1 in revocations))
  end

  # Stored at the moment its ends say, so a later drop of the license writes the same ones.
  defp recorded({kind, value, exp}, now) do
    {_count, _rows} =
      Repo.insert_all(
        Revocation,
        [
          %{
            kind: kind,
            value: value,
            exp: exp,
            inserted_at: DateTime.from_unix!(now * 1_000_000, :microsecond)
          }
        ],
        on_conflict: :nothing,
        conflict_target: [:kind, :value]
      )

    revoked(kind, value)
  end

  defp revoked("jti", jti), do: deleted([jti])

  defp revoked("kid", kid) do
    stored = Repo.all(from l in StoredLicense, where: l.kid == ^kid)
    ended(stored, revoked_at(stored), Clock.unix_now())
  end

  defp raised do
    {1, _rows} = Repo.update_all("licensing_version", inc: [version: 1])
    second_factor_cover()
  end

  @doc """
  Records, as the governance plane's own decision `license.receive`, what an answer of the license
  server wrote, from a report or from a registration (`from`), since the version was `before`:
  no person decides it, and the database traces each write of licenses (D-266). Records nothing
  when the answer wrote nothing. Run in the transaction of the answer.
  """
  @spec received(non_neg_integer(), :report | :registration) :: :ok
  def received(before, from) do
    if version() == before,
      do: :ok,
      else: governance_decision("license.receive", %{"from" => Atom.to_string(from)})
  end

  # D-266: in the transaction of the write, so the database finds the decision that explains it.
  defp governance_decision(action, details) do
    _event = Audit.allowed!(Scope.governance(), action, details: details)
    :ok
  end

  # D-257: after the last license that names `required_second_factor` ends, the requirement covers
  # only the people whose accounts existed then. `Ehos.Accounts` cannot read the licenses, since
  # this context depends on it, so each write of licenses tells it when the feature's cover ends,
  # in the same transaction. The end is known ahead, so a lapse by time needs no write.
  defp second_factor_cover,
    do:
      Accounts.put_second_factor_cover!(second_factor_covered_until(), Clock.current().utc_now())

  # The latest end of the stored licenses that name the feature, a license bought ahead included,
  # so a gap before it is no end (D-212), or of the end already recorded for it; nil if none ever
  # named it.
  defp second_factor_covered_until(opts \\ []) do
    name = Feature.name(Features.required_second_factor())

    recorded =
      Repo.one(
        from(e in "licensing_feature_ends", where: e.name == ^name, select: e.ended_at),
        opts
      )

    stored =
      Repo.all(
        from(l in StoredLicense, where: l.edition == "ee" and ^name in l.features),
        opts
      )

    revoked = revoked_at(stored, opts)

    [recorded | Enum.map(stored, &ended_at(&1, revoked, nil))]
    |> Enum.reject(&is_nil/1)
    |> Enum.max(fn -> nil end)
    |> then(&(&1 && DateTime.from_unix!(&1)))
  end

  @doc """
  Writes when the cover of `required_second_factor` ends, as each write of licenses does (D-257),
  where the stored end is missing or differs from the licenses': on an installation that held
  licenses before EHOS kept it, or after a release that did not keep it wrote licenses. A node
  calls it when it loads the licenses; it takes the version's lock only to write. `opts` go to the
  reads and to the transaction, as `timeout:`; the transaction waits at most 2 seconds for the
  version's lock, as `release_revocations/2` does.
  """
  @spec sync_second_factor_cover(keyword()) :: :ok
  def sync_second_factor_cover(opts \\ []) do
    if out_of_date?(opts), do: write_second_factor_cover(opts), else: :ok
  end

  defp out_of_date?(opts),
    do: Accounts.second_factor_cover_stored(opts) != {:ok, second_factor_covered_until(opts)}

  defp write_second_factor_cover(opts) do
    {:ok, :ok} =
      Repo.transact(
        fn ->
          %{num_rows: _rows} = Repo.query!("SET LOCAL lock_timeout = '2s'", [], opts)
          :ok = lock()

          # Read again under the lock: a write of licenses in between wrote it already.
          if out_of_date?(opts), do: :ok = second_factor_cover_written(opts)

          {:ok, :ok}
        end,
        opts
      )

    :ok
  end

  # D-266: the database traces the end of the cover, and no person decides this write of it.
  defp second_factor_cover_written(opts) do
    until = second_factor_covered_until(opts)
    :ok = Accounts.put_second_factor_cover!(until, Clock.current().utc_now())

    governance_decision("license.second_factor_cover", %{
      "covered_until" => until && DateTime.to_iso8601(until)
    })
  end

  @doc "The registration an administrator started last, or `nil`."
  @spec registration() :: PendingRegistration.t() | nil
  def registration, do: Repo.get(PendingRegistration, true)

  @doc """
  Keeps a new registration, pending, in place of the one before: `fields` are its codes, its
  address, its interval, when it ends and when it starts, and who started it.
  """
  @spec start_registration(map()) :: PendingRegistration.t()
  def start_registration(fields) do
    row = Map.merge(fields, %{id: true, state: :pending})

    Repo.insert!(struct(PendingRegistration, row),
      on_conflict: :replace_all,
      conflict_target: [:id]
    )
  end

  @doc """
  Changes the pending registration whose code is `device_code`: `changes` set its interval and
  next poll, or how it ended. A registration replaced meanwhile is left as it is.
  """
  @spec registration_changed(String.t(), keyword()) :: :ok
  def registration_changed(device_code, changes) do
    {_count, _rows} =
      Repo.update_all(
        from(r in PendingRegistration,
          where: r.device_code == ^device_code and r.state == :pending
        ),
        set: changes
      )

    :ok
  end

  @doc """
  Sets `state`, how the registration whose code is `device_code` ended with the license server's
  answer, also when another node found the code past its end meanwhile. A registration replaced
  meanwhile is left as it is.
  """
  @spec registration_answered(String.t(), :registered | :failed) :: :ok
  def registration_answered(device_code, state) do
    {_count, _rows} =
      Repo.update_all(from(r in PendingRegistration, where: r.device_code == ^device_code),
        set: [state: state]
      )

    :ok
  end

  @doc """
  Takes, until the transaction ends, the report's own lock: one node at a time decides whether a
  report or a poll is due. Never D-47's lock, which every grant takes.
  """
  @spec lock_calls() :: :ok
  def lock_calls do
    %{rows: [[_void]]} =
      Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [
        "ehos.licensing.calls"
      ])

    :ok
  end

  @doc "The report's row: whether it is full, when the next is due, and the last one sent."
  @spec report() :: ReportState.t()
  def report, do: Repo.get!(ReportState, true)

  @doc "Sets the report's `changes`: its next time, its count of failures, or the last one sent."
  @spec report_changed(keyword()) :: :ok
  def report_changed(changes) do
    {1, _rows} = Repo.update_all(ReportState, set: changes)
    :ok
  end

  @doc "The Enterprise request's row: the last state of the request that the server said."
  @spec enterprise_request() :: StoredEnterpriseRequest.t()
  def enterprise_request, do: Repo.get!(StoredEnterpriseRequest, true)

  @doc """
  Keeps `state`, the state of the last Enterprise request as the license server said it, in place
  of the one before, as known from `known_at`; `nil` when the server says the installation did
  not ask.
  """
  @spec enterprise_state_changed(EnterpriseRequest.state() | nil, integer()) :: :ok
  def enterprise_state_changed(nil, known_at) do
    enterprise_request_changed(
      state_known_at: known_at,
      request_id: nil,
      state: nil,
      asked_at: nil,
      terms_agreed: nil,
      decide_by: nil,
      license_by: nil,
      license: nil,
      reason: nil
    )
  end

  def enterprise_state_changed(state, known_at) do
    enterprise_request_changed(
      state_known_at: known_at,
      request_id: state.id,
      state: state.state,
      asked_at: state.asked_at,
      terms_agreed: state.terms_agreed,
      decide_by: state.decide_by,
      license_by: state.license_by,
      license: state.license,
      reason: state.reason
    )
  end

  @doc "Keeps when a person last opened the license server's page to ask for Enterprise."
  @spec enterprise_page_opened(integer()) :: :ok
  def enterprise_page_opened(at), do: enterprise_request_changed(page_opened_at: at)

  defp enterprise_request_changed(changes) do
    {1, _rows} = Repo.update_all(StoredEnterpriseRequest, set: changes)
    :ok
  end
end
