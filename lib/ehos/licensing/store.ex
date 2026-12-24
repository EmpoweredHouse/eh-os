defmodule Ehos.Licensing.Store do
  @moduledoc """
  What the installation keeps of its licenses in its database (D-212): its key pair, the licenses
  it holds, what its answers revoked, when each Enterprise feature and Enterprise itself last
  stopped (D-247), and the version every write raises in the same transaction, which a node reads
  to learn cheaply whether anything changed; and its calls to the license
  server: the registration it started, its report, and its Enterprise request (D-251).
  """

  import Ecto.Query, only: [from: 2]

  alias Ehos.Clock

  alias Ehos.Licensing.{
    EnterpriseRequest,
    Feature,
    InstallationKey,
    License,
    PendingRegistration,
    Queue,
    Release,
    ReportState,
    Revocation,
    StoredEnterpriseRequest,
    StoredLicense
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
    revoked = revoked_at(stored, opts)

    stored
    |> Enum.map(&{&1, ended_at(&1, revoked, nil)})
    |> Enum.filter(fn {_stored, ended} -> ended != nil and ended <= now end)
    |> Enum.reduce(%{enterprise: enterprise, features: features}, &later_end(&1, &2, known()))
  end

  @doc """
  When the stored EE license `stored` stopped turning its features on, or `nil` if it never
  started: its `exp`, the moment the installation stored the revocation of its `jti` or its
  `kid` (`revoked`, as `revoked_at/1` reads them), or `now` when it goes now, whichever came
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

  @doc """
  When the installation stored each revocation of a license among `stored` or of its key, by
  `{kind, value}`, in Unix seconds. It reads only those rows, by the unique index of revocations.
  """
  @spec revoked_at([StoredLicense.t()], keyword()) :: %{{String.t(), String.t()} => integer()}
  def revoked_at(stored, opts \\ [])
  def revoked_at([], _opts), do: %{}

  def revoked_at(stored, opts) do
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
  The `kid`s and `jti`s the installation's answers revoked. `opts` go to the query, as
  `timeout:`.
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
        # The same license signed again, by a recovery key after a key is revoked, keeps its
        # jti and its claims and replaces the token signed before, where it came from, and the
        # key that signed it: a revocation of that key ends it, not one of the key before.
        on_conflict: {:replace, [:token, :from_report, :kid, :features]},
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
    known = known()
    ends = for license <- stored, ended = ended_at(license, revoked, now), do: {license, ended}

    rows =
      for {license, ended} <- ends,
          name <- license.features,
          MapSet.member?(known, name),
          reduce: %{} do
        rows -> Map.update(rows, name, ended, &max(&1, ended))
      end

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
  Records that the key `kid`, or the license `jti`, is revoked, deletes a revoked license, and
  raises the version. `exp` is a revoked EE license's end, `nil` otherwise. The stored EE licenses
  it ends write when their features stopped, now (D-247); a license signed by a revoked key stays
  stored, refused, until a later write drops it.
  """
  @spec revoke(:kid | :jti, String.t(), integer() | nil) :: :ok
  def revoke(kind, value, exp \\ nil) when kind in [:kid, :jti] and is_binary(value) do
    {:ok, :ok} =
      Repo.transact(fn ->
        :ok = lock()
        now = Clock.unix_now()
        kind = Atom.to_string(kind)

        # Stored at the moment its ends say, so a later drop of the license writes the same ones.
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

        :ok = revoked(kind, value)
        {:ok, raised()}
      end)

    :ok
  end

  defp revoked("jti", jti), do: deleted([jti])

  defp revoked("kid", kid) do
    stored = Repo.all(from l in StoredLicense, where: l.kid == ^kid)
    ended(stored, revoked_at(stored), Clock.unix_now())
  end

  defp raised do
    {1, _rows} = Repo.update_all("licensing_version", inc: [version: 1])
    :ok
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
