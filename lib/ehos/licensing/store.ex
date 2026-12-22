defmodule Ehos.Licensing.Store do
  @moduledoc """
  What the installation keeps of its licenses in its database (D-212): its key pair, the licenses
  it holds, what its answers revoked, and the version every write raises in the same transaction,
  which a node reads to learn cheaply whether anything changed; and its calls to the license
  server: the registration it started, its report, and its Enterprise request (D-251).
  """

  import Ecto.Query, only: [from: 2]

  alias Ehos.Licensing.{
    EnterpriseRequest,
    InstallationKey,
    License,
    PendingRegistration,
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
  `version/1` and `ee_exp/1` in one query, from the one row that holds both: a node that reloads
  reads the end of Enterprise with no query of its own that could fail.
  """
  @spec version_and_ee_exp(keyword()) :: {non_neg_integer(), integer() | nil}
  def version_and_ee_exp(opts \\ []),
    do: Repo.one!(from(v in "licensing_version", select: {v.version, v.ee_exp}), opts)

  @doc "The latest `exp` of an EE license the installation ever held, or `nil`."
  @spec ee_exp() :: integer() | nil
  def ee_exp, do: Repo.one!(from(v in "licensing_version", select: v.ee_exp))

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
            installed_by_id: installed_by,
            from_report: from_report
          }
        ],
        # The same license signed again, by a recovery key after a key is revoked, keeps its
        # jti and its claims and replaces the token signed before, and where it came from.
        on_conflict: {:replace, [:token, :from_report]},
        conflict_target: [:jti]
      )

    # Only what the queue dropped: a stored license this node cannot check, as one signed with a
    # key only a newer release knows, stays for the node that can.
    {_count, _rows} = Repo.delete_all(from l in StoredLicense, where: l.jti in ^dropped)
    _ = if license.edition == :ee, do: ee_ended(license.exp)
    raised()
  end

  @doc """
  Drops the stored licenses whose `jti`s are `dropped`, and raises the version. Run in the
  transaction of the decision, after `lock/0`.
  """
  @spec drop([String.t()]) :: :ok
  def drop(dropped) do
    {_count, _rows} = Repo.delete_all(from l in StoredLicense, where: l.jti in ^dropped)
    raised()
  end

  defp ee_ended(exp) do
    {1, _rows} =
      Repo.update_all(
        from(v in "licensing_version",
          update: [set: [ee_exp: fragment("GREATEST(?, ?)", v.ee_exp, ^exp)]]
        ),
        []
      )
  end

  @doc """
  Records that the key `kid`, or the license `jti`, is revoked, deletes a revoked license, and
  raises the version. `exp` is a revoked EE license's end, `nil` otherwise.
  """
  @spec revoke(:kid | :jti, String.t(), integer() | nil) :: :ok
  def revoke(kind, value, exp \\ nil) when kind in [:kid, :jti] and is_binary(value) do
    {:ok, :ok} =
      Repo.transact(fn ->
        :ok = lock()

        {_count, _rows} =
          Repo.insert_all(
            Revocation,
            [%{kind: Atom.to_string(kind), value: value, exp: exp}],
            on_conflict: :nothing,
            conflict_target: [:kind, :value]
          )

        {_count, _rows} = deleted(kind, value)
        {:ok, raised()}
      end)

    :ok
  end

  defp deleted(:jti, jti), do: Repo.delete_all(from l in StoredLicense, where: l.jti == ^jti)
  defp deleted(:kid, _kid), do: {0, nil}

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
