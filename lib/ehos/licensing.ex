defmodule Ehos.Licensing do
  @moduledoc """
  An installation's licenses (D-212): its identity, the licenses it holds, which one is in force,
  and whether an Enterprise feature is on. Every Enterprise feature asks `enabled?/1` before it
  widens access or adds something, and nothing else decides it.

  - A feature is a function of `Ehos.Licensing.Features`, one for each entry of
    `priv/licensing/features.json`, and is asked for only as a direct call of it (D-247). This
    module exports no other part of the license check, so code outside it can neither build a
    feature nor reach the keys, the node's memory or the store; `Ehos.Application` starts its
    processes from `keys_child/0` and `node_children/1`, which take no options.

  - `show/1` and `install/2` are what the console's License page and EHOS's API do, each needing
    `ehos.license.manage`, which only `ehos.administrator` holds, at the platform. Installing is a
    decision in the audit record, allowed or refused; reading is recorded only when refused.
  - A license is checked with no network call, by every rule of D-212, against the keys and the
    revocations the release carries (`Ehos.Licensing.Release`) and those the installation keeps.
  - `enabled?/1` asks the node's process (`Ehos.Licensing.Node`), which holds the licenses in
    memory: no database read and no signature check while memory says on.
  - `register/1`, `refresh/1`, `request_enterprise/2` and `set_report/2` reach the license
    server, or say how the installation reports to it, under the same capability; each is a
    decision in the audit record.
    The calls themselves are made outside the decision's transaction, bounded, and whatever they
    end in, the licenses the installation holds stay in force.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Applications,
      Ehos.Audit,
      Ehos.Authority,
      Ehos.Clock,
      Ehos.EgressProxy,
      Ehos.Environments,
      Ehos.Repo,
      Ehos.Version
    ],
    # D-247: never Feature, Keys, Node, Caller, Queue, Store or Release.
    exports: [
      Client,
      Features,
      License,
      Registration,
      Report,
      Server
    ]

  alias Ehos.Accounts.Scope
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Clock

  alias Ehos.Licensing.{
    Caller,
    Client,
    Enterprise,
    EnterpriseRequest,
    Feature,
    Keys,
    License,
    Node,
    PendingRegistration,
    Queue,
    Registration,
    Release,
    Report,
    Server,
    Store
  }

  @manage "ehos.license.manage"

  @typedoc "A license as the console and EHOS's API show it; the times are UTC."
  @type license_reading :: %{
          jti: String.t(),
          edition: :ce | :ee,
          org: String.t(),
          features: [String.t()],
          report: 1..30 | :none,
          issued_at: DateTime.t(),
          not_before: DateTime.t(),
          expires_at: DateTime.t() | nil,
          in_force: boolean()
        }

  @typedoc """
  The installation's licenses as the License page shows them: its identifier, its state
  (`t:Ehos.Licensing.Queue.state/0`), the license in force, every license it holds, the latest
  `iat` first, and the features this release knows.
  """
  @type reading :: %{
          identifier: String.t(),
          state: Queue.state(),
          in_force: license_reading() | nil,
          licenses: [license_reading()],
          known_features: [String.t()],
          server: String.t() | nil,
          registration: registration_reading() | nil,
          report: report_reading(),
          enterprise_request: enterprise_reading() | nil,
          enterprise_request_sent: enterprise_sent_reading() | nil
        }

  @typedoc """
  The state of the installation's last Enterprise request, as the license server last said it
  (D-251): its identifier; `waiting` for a decision, `accepted`, `licensed` or `closed`; when it
  arrived; when a decision is promised by; when the EE license is promised by, `nil` until the
  terms are agreed; the EE license's `jti` once licensed; and the issuer's reason once closed,
  each control or format character shown as its code point. The times are UTC.
  """
  @type enterprise_reading :: %{
          id: String.t(),
          state: :waiting | :accepted | :licensed | :closed,
          asked_at: DateTime.t(),
          decide_by: DateTime.t(),
          license_by: DateTime.t() | nil,
          license: String.t() | nil,
          reason: String.t() | nil
        }

  @typedoc """
  The last Enterprise request EHOS sent: what it asked with, when, how the call ended, as a
  report's result says it, `request_open` when the server refused it for an open request, and the
  identifier of the request the server made of it, `nil` unless the server took it.
  """
  @type enterprise_sent_reading :: %{
          legal_name: String.t(),
          country: String.t(),
          contact: String.t() | nil,
          sent_at: DateTime.t(),
          result: String.t(),
          request_id: String.t() | nil
        }

  @typedoc """
  The registration an administrator started last: the code to enter at the address, until when it
  holds, and its state, `pending` until the license comes (`registered`), the administrator
  refuses it (`denied`), the code ends (`expired`), or the server refuses it or sends a license
  EHOS refuses (`failed`).
  """
  @type registration_reading :: %{
          user_code: String.t(),
          verification_uri: String.t(),
          verification_uri_complete: String.t() | nil,
          expires_at: DateTime.t(),
          state: :pending | :registered | :denied | :expired | :failed
        }

  @typedoc """
  How the installation reports: `full`, whether it sends the full report or only its minimum;
  `next_at`, when the next one is due, `nil` while none is scheduled; and `last`, the last one
  sent, its body exactly as sent, when, and how it ended (`Ehos.Licensing.Report.result/1`).
  """
  @type report_reading :: %{
          full: boolean(),
          next_at: DateTime.t() | nil,
          last: %{body: String.t(), sent_at: DateTime.t(), result: String.t()} | nil
        }

  @typedoc """
  Why installing a license was refused; each is recorded: `:forbidden`, the caller does not hold
  `ehos.license.manage` at the platform; `:superseded`, a license the installation holds replaces
  it already, as a later CE license or a later EE license over its whole period; or a rule of the
  check (`t:Ehos.Licensing.License.refusal/0`).
  """
  @type refusal :: :forbidden | :superseded | License.refusal()

  @typedoc """
  Why a call to the license server was refused or failed: `:forbidden`, as above; `:off`, the
  chart sets no address of the license server; `:unregistered`, no license is in force to report
  for; `:no_report`, the license in force says `none`; `:upgrade`, an upgrade rolls out and its
  newer pods report; or `{:license_server, error}`, the call failed
  (`t:Ehos.Licensing.Client.error/0`), and the licenses held stay in force.
  """
  @type call_refusal ::
          :forbidden
          | :off
          | :unregistered
          | :no_report
          | :upgrade
          | {:license_server, Client.error()}

  @typedoc """
  Why asking for Enterprise was refused: a `t:call_refusal/0`; a field out of the protocol's bounds
  (`t:Ehos.Licensing.EnterpriseRequest.refusal/0`); or `:request_open`, the installation has an
  open request, whose state the reading shows.
  """
  @type request_refusal :: call_refusal() | EnterpriseRequest.refusal() | :request_open

  @doc """
  Whether the Enterprise feature `feature` is on, from this node's memory and the clock. Called
  only as `enabled?(Features.<name>())` (D-247).
  """
  @spec enabled?(Feature.t()) :: boolean()
  def enabled?(%Feature{} = feature), do: feature |> Feature.name() |> Node.enabled?()

  @doc """
  The process that loads the keys and revocations the release carries, read once when the node
  starts, before anything checks a license.
  """
  @spec keys_child() :: Supervisor.child_spec()
  def keys_child, do: Keys.child_spec([])

  @doc """
  The node's processes: the licenses it holds in memory, and the calls to the license server, when
  `start?` is true, as a release starts them; none when it is false, as in the tests, which start
  their own.
  """
  @spec node_children(boolean()) :: [Supervisor.child_spec()]
  def node_children(true = _start?), do: [Node.child_spec([]), Caller.child_spec([])]
  def node_children(false = _start?), do: []

  @doc "The longest license the installation keeps, in bytes."
  @spec max_license_bytes() :: pos_integer()
  def max_license_bytes, do: License.max_length()

  @doc "The installation's identifier: its public key's RFC 7638 thumbprint."
  @spec identifier() :: String.t()
  def identifier, do: Store.identity().kid

  @doc "The installation's licenses, for `scope`."
  @spec show(Scope.t() | nil) :: {:ok, reading()} | {:error, :forbidden}
  def show(scope) do
    if allowed?(scope) do
      {:ok, reading(Clock.unix_now())}
    else
      _ = Audit.refused(scope, "license.read", :missing_capability, capability: @manage)
      {:error, :forbidden}
    end
  end

  @doc """
  Installs, as a decision of `scope`, the license `token`, after checking it by every rule of
  D-212. The licenses it makes unneeded are dropped. A license held already is installed again,
  its token replacing the one stored.
  """
  @spec install(Scope.t() | nil, term()) :: {:ok, license_reading()} | {:error, refusal()}
  def install(scope, token) do
    Audit.decide(
      scope,
      "license.install",
      [capability: @manage, scope: :platform],
      fn ->
        # D-47: first, before the capability is checked.
        :ok = Authority.lock_bindings(:shared)

        with :ok <- may_install(scope),
             :ok = Store.lock(),
             now = Clock.unix_now(),
             sub = identifier(),
             {:ok, license} <- License.verify(token, context(sub, now, 0)),
             {stored, refused} = Node.checked(Node.context(keys(), sub, Store.revocations(), now)),
             held = Queue.held([license | stored], now),
             :ok <- kept(license, held) do
          # The license installed keeps its jti, even where its row held a token now refused.
          dropped = (jtis(stored) -- jtis(held)) ++ (refused -- [license.jti])
          :ok = Store.put(license, dropped, scope.person.id)

          {:ok, license_reading(license, Queue.in_force(held, now)),
           details: %{"jti" => license.jti, "edition" => Atom.to_string(license.edition)}}
        end
      end,
      # A file refused for its content can be sent again at will (D-169).
      bounded: true
    )
    |> told_forbidden()
  end

  # Recorded as a missing capability, counted apart from the file's refusals, and told as forbidden.
  defp told_forbidden({:error, :missing_capability}), do: {:error, :forbidden}
  defp told_forbidden(result), do: result

  defp kept(license, held),
    do: if(license.jti in jtis(held), do: :ok, else: {:error, :superseded})

  defp jtis(licenses), do: Enum.map(licenses, & &1.jti)

  defp reading(now) do
    sub = identifier()
    licenses = verified(sub, now)
    in_force = Queue.in_force(licenses, now)

    %{
      identifier: sub,
      state: Queue.state(licenses, now, Store.ee_exp()),
      in_force: in_force && license_reading(in_force, in_force),
      licenses:
        licenses
        |> Enum.sort_by(&{&1.iat, &1.jti}, :desc)
        |> Enum.map(&license_reading(&1, in_force)),
      known_features: Enum.map(Release.current().features(), &Feature.name/1),
      server: Server.current().address(),
      registration: registration_reading(Store.registration(), now),
      report: report_reading(Store.report())
    }
    |> Map.merge(enterprise_readings(Store.enterprise_request()))
  end

  defp enterprise_readings(stored) do
    %{
      enterprise_request: stored.state && enterprise_reading(stored_state(stored)),
      enterprise_request_sent:
        stored.sent_at &&
          %{
            legal_name: stored.legal_name,
            country: stored.country,
            contact: stored.contact,
            sent_at: DateTime.from_unix!(stored.sent_at),
            result: stored.result,
            request_id: stored.sent_request_id
          }
    }
  end

  defp stored_state(stored) do
    %{
      id: stored.request_id,
      state: stored.state,
      asked_at: stored.asked_at,
      decide_by: stored.decide_by,
      license_by: stored.license_by,
      license: stored.license,
      reason: stored.reason
    }
  end

  defp enterprise_reading(state) do
    %{
      id: state.id,
      state: state.state,
      asked_at: DateTime.from_unix!(state.asked_at),
      decide_by: DateTime.from_unix!(state.decide_by),
      license_by: state.license_by && DateTime.from_unix!(state.license_by),
      license: state.license,
      reason: state.reason && EnterpriseRequest.shown(state.reason)
    }
  end

  defp registration_reading(nil, _now), do: nil

  defp registration_reading(%PendingRegistration{} = registration, now) do
    # A code past its end that no node polled since is shown as ended.
    state =
      if registration.state == :pending and now >= registration.expires_at,
        do: :expired,
        else: registration.state

    %{
      user_code: registration.user_code,
      verification_uri: registration.verification_uri,
      verification_uri_complete: registration.verification_uri_complete,
      expires_at: DateTime.from_unix!(registration.expires_at),
      state: state
    }
  end

  defp report_reading(report) do
    %{
      full: report.full,
      next_at: report.next_at && DateTime.from_unix!(report.next_at),
      last:
        report.body &&
          %{
            body: report.body,
            sent_at: DateTime.from_unix!(report.sent_at),
            result: report.result
          }
    }
  end

  @doc """
  Starts the installation's registration, as a decision of `scope`: asks the license server for a
  code, keeps it, and polls for the license on this node at the interval the server gives. Answers
  the code to enter at the address. `opts` go to `Ehos.Licensing.Client`.
  """
  @spec register(Scope.t() | nil, keyword()) ::
          {:ok, registration_reading()} | {:error, call_refusal()}
  def register(scope, opts \\ []) do
    with {:ok, server} <- decided(scope, "license.register", fn -> :ok end),
         now = Clock.unix_now(),
         {:ok, registration} <- called(Registration.start(server, scope.person.id, now, opts)) do
      :ok = Caller.poke()
      {:ok, registration_reading(registration, now)}
    end
  end

  @doc """
  Sends the report now, as "Check now" asks, as a decision of `scope`, and keeps what its answer
  brings. Answers the reading after it. `opts` go to `Ehos.Licensing.Client`.
  """
  @spec refresh(Scope.t() | nil, keyword()) :: {:ok, reading()} | {:error, call_refusal()}
  def refresh(scope, opts \\ []) do
    with {:ok, server} <- decided(scope, "license.refresh", &reports/0),
         now = Clock.unix_now(),
         :ok <- refreshed(Report.run(server, now, Keyword.put(opts, :force, true))) do
      {:ok, reading(now)}
    end
  end

  defp reports do
    case Report.reporting(Clock.unix_now()) do
      {:ok, _license} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Asks the license server for Enterprise, as a decision of `scope`, with `params` as the License
  page's form or EHOS's API give them: `"legal_name"`, `"country"` and an optional `"contact"`.
  The installation must be registered, and signs the request with its key; while it holds an EE
  license in force, the request asks for the next period. Answers the state of the new request;
  while one is open, the server refuses, and the reading shows the open one.
  `opts` go to `Ehos.Licensing.Client`.
  """
  @spec request_enterprise(Scope.t() | nil, term(), keyword()) ::
          {:ok, enterprise_reading()} | {:error, request_refusal()}
  def request_enterprise(scope, params, opts \\ []) do
    with {:ok, {server, ask}} <- asked(scope, params),
         now = Clock.unix_now(),
         {:ok, state} <- requested(Enterprise.ask(server, ask, scope.person.id, now, opts)) do
      # The answer's own state: a report's answer may change the row since.
      {:ok, enterprise_reading(state)}
    end
  end

  defp asked(scope, params) do
    Audit.decide(
      scope,
      "license.request_enterprise",
      [capability: @manage, scope: :platform],
      fn ->
        # D-47: first, before the capability is checked.
        :ok = Authority.lock_bindings(:shared)

        with :ok <- may_install(scope),
             {:ok, server} <- server(),
             # An installation the license server does not know is refused there; one that
             # holds no license has not registered. The decision and the license come in the
             # answer to a report, so a license that allows none leaves no way for them to arrive.
             :ok <- reports(),
             {:ok, ask} <- EnterpriseRequest.ask(params) do
          # The contact is a person's address: the audit record keeps whether there was one.
          {:ok, {server, ask},
           details: %{
             "legal_name" => Audit.given(ask.legal_name),
             "country" => ask.country,
             "contact" => not is_nil(ask.contact)
           }}
        end
      end,
      # A field refused for its bounds can be sent again at will (D-169).
      bounded: true
    )
    |> told_forbidden()
  end

  defp requested({:ok, state}), do: {:ok, state}
  defp requested({:error, :request_open}), do: {:error, :request_open}
  defp requested({:error, error}), do: {:error, {:license_server, error}}

  defp refreshed({:sent, :ok}), do: :ok
  defp refreshed({:sent, error}), do: {:error, {:license_server, error}}
  defp refreshed(reason), do: {:error, reason}

  defp called({:ok, value}), do: {:ok, value}
  defp called({:error, error}), do: {:error, {:license_server, error}}

  # The decision to call: the capability, an address to call, and what `check` adds. The call is
  # made after the decision commits, outside its transaction.
  defp decided(scope, action, check) do
    Audit.decide(
      scope,
      action,
      [capability: @manage, scope: :platform],
      fn ->
        # D-47: first, before the capability is checked.
        :ok = Authority.lock_bindings(:shared)

        with :ok <- may_install(scope),
             {:ok, server} <- server(),
             :ok <- check.() do
          {:ok, server, []}
        end
      end,
      bounded: true
    )
    |> told_forbidden()
  end

  defp server do
    case Server.current().address() do
      nil -> {:error, :off}
      server -> {:ok, server}
    end
  end

  @doc """
  Sends the full report, `full` true, or only its minimum, as a decision of `scope`. Answers the
  report's reading.
  """
  @spec set_report(Scope.t() | nil, boolean()) :: {:ok, report_reading()} | {:error, :forbidden}
  def set_report(scope, full) when is_boolean(full) do
    Audit.decide(
      scope,
      "license.report",
      [capability: @manage, scope: :platform],
      fn ->
        :ok = Authority.lock_bindings(:shared)

        with :ok <- may_install(scope) do
          :ok = Store.report_changed(full: full)
          {:ok, report_reading(Store.report()), details: %{"full" => full}}
        end
      end
    )
    |> told_forbidden()
  end

  # The licenses stored that hold, as a node loads them.
  defp verified(sub, now),
    do: keys() |> Node.context(sub, Store.revocations(), now) |> Node.held()

  defp context(sub, now, margin),
    do: keys() |> Node.context(sub, Store.revocations(), now) |> Map.put(:margin, margin)

  defp keys, do: Release.current().keys()

  defp license_reading(license, in_force) do
    %{
      jti: license.jti,
      edition: license.edition,
      org: license.org,
      features: license.features,
      report: license.report,
      issued_at: DateTime.from_unix!(license.iat),
      not_before: DateTime.from_unix!(license.nbf),
      expires_at: license.exp && DateTime.from_unix!(license.exp),
      in_force: in_force != nil and in_force.jti == license.jti
    }
  end

  @doc """
  Whether the installation waits for a license: the chart sets the address of the license server,
  and no license is in force, as the process `node` holds the licenses
  (`Ehos.Licensing.Node.in_force?/1`). It says nothing about the licenses themselves, so any
  person who opens the console may be told. It reads no database while a license is in force, so
  a page can ask it on each request; a license revoked meanwhile counts until the node's hourly
  check, as for `enabled?/1`. An installation with no license server holds its licenses from
  files by choice, so it waits for nothing.
  """
  @spec waits_for_license?(atom()) :: boolean()
  def waits_for_license?(node \\ Node),
    do: Server.current().address() != nil and not Node.in_force?(node)

  @doc "Whether `scope` holds `ehos.license.manage` at the platform, for a page's link."
  @spec manages?(Scope.t() | nil) :: boolean()
  def manages?(scope), do: allowed?(scope)

  defp may_install(scope),
    do: if(allowed?(scope), do: :ok, else: {:error, :missing_capability})

  defp allowed?(scope), do: Authority.allowed?(scope && scope.person, @manage, :platform)
end
