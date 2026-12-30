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
    memory: the caller reads no database and checks no signature, and the process reads the
    version at most every 5 seconds when asked, so a write through another node reaches it at the
    first question with a read due, or the questions after the read that question has made.
  - `register/1`, `refresh/1` and `set_report/2` reach the license server, or say how the
    installation reports to it, and `enterprise_page/1` signs the token that opens the license
    server's page to ask for Enterprise, under the same capability; each is a decision in the
    audit record.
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
      Ehos.Mailer,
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
    EnterpriseRequest,
    EnterpriseTerm,
    Feature,
    Keys,
    License,
    Messages,
    Node,
    PendingRegistration,
    Queue,
    Registration,
    Release,
    Report,
    Server,
    Store,
    Warnings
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
  `iat` first, and the features this release knows, by name in `known_features` and in
  `features` with each one's label and whether it is on (D-247).
  """
  @type reading :: %{
          identifier: String.t(),
          state: Queue.state(),
          in_force: license_reading() | nil,
          licenses: [license_reading()],
          known_features: [String.t()],
          features: [feature_reading()],
          server: String.t() | nil,
          registration: registration_reading() | nil,
          report: report_reading(),
          enterprise_request: enterprise_reading() | nil,
          enterprise: term_reading() | nil,
          warning: warning_reading() | nil,
          lapses: [lapse_reading()]
        }

  @typedoc """
  A warning about the end of the Enterprise license (D-247): `ending` before it, `lapsed` for 30
  days after it; its threshold (`t:Ehos.Licensing.Queue.threshold/0`); the end, as a time and as a
  UTC date; the whole days left, 0 once it passed; whether a person may close the banner that
  shows it; and the features that end then, with their labels.
  """
  @type warning_reading :: %{
          state: :ending | :lapsed,
          threshold: Queue.threshold(),
          ends_at: DateTime.t(),
          date: Date.t(),
          days_left: non_neg_integer(),
          closable: boolean(),
          features: [%{name: String.t(), label: String.t()}]
        }

  @typedoc """
  The banner a person sees in the console (D-247): the warning, and whether the person may install
  a license, which gives them the way to the License page.
  """
  @type banner :: %{warning: warning_reading(), manages: boolean()}

  @typedoc "A lapse the License page names: the UTC date the features stopped, and the features."
  @type lapse_reading :: %{date: Date.t(), features: [%{name: String.t(), label: String.t()}]}

  @typedoc "An Enterprise feature this release knows: its name, its label, and whether it is on."
  @type feature_reading :: %{name: String.t(), label: String.t(), on: boolean()}

  @typedoc """
  Why `require/1` refused an Enterprise feature (D-247): the feature's name and label, its state,
  and the date of that state, a UTC date: when the license that turns it on starts, or when the
  last one ended; `nil` for `not_licensed`. Everything the refusal's sentence needs.
  """
  @type enterprise_required :: %{
          feature: String.t(),
          label: String.t(),
          state: :not_licensed | :starts_later | :lapsed,
          date: Date.t() | nil
        }

  @typedoc """
  When the installation's Enterprise licenses end (`Ehos.Licensing.EnterpriseTerm`), `nil` while
  no Enterprise license is in force and none lapsed: `ends_at`, the end of the Enterprise
  licenses held back to back from the one in force, or when the last one ended; `ended`;
  `days_left`; `renewal_from`, from when a request asks for the next period, 60 days before the
  end; `renewal_open`; and `notice`, what the console says to everyone: `nil`, `ending` from 60
  days before, `urgent` from 14 days before, or `lapsed` after the end; and `online`, whether
  the console can ask the license server for the next period: a license server is set and the
  license in force allows a report. Without it, an administrator installs the next license from a
  file. The times are UTC.
  """
  @type term_reading :: %{
          ends_at: DateTime.t(),
          ended: boolean(),
          days_left: non_neg_integer(),
          renewal_from: DateTime.t(),
          renewal_open: boolean(),
          notice: nil | :ending | :urgent | :lapsed,
          online: boolean()
        }

  @typedoc """
  The state of the installation's last Enterprise request, as the license server last said it
  (D-251): its identifier; `waiting` for a decision, `accepted`, `licensed` or `closed`; when it
  arrived; whether the company and EmpoweredHouse agreed the terms; EmpoweredHouse's internal
  targets for a decision and for the EE license, as the server sent them for earlier releases and
  shown nowhere (D-254), `nil` when it sent none; the EE license's `jti` once licensed; and the
  issuer's reason once closed, each control or format character shown as its code point. The
  times are UTC.
  """
  @type enterprise_reading :: %{
          id: String.t(),
          state: :waiting | :accepted | :licensed | :closed,
          asked_at: DateTime.t(),
          terms_agreed: boolean(),
          decide_by: DateTime.t() | nil,
          license_by: DateTime.t() | nil,
          license: String.t() | nil,
          reason: String.t() | nil
        }

  @typedoc """
  The address of the license server's page to ask for Enterprise (D-251), with the token that
  opens it in its fragment, and when the token ends, in UTC. The token works once.
  """
  @type enterprise_page :: %{url: String.t(), expires_at: DateTime.t()}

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
  newer pods report; `:replaced`, another person started a new code since the page showed what
  waits, and that code stays; or `{:license_server, error}`, the call failed
  (`t:Ehos.Licensing.Client.error/0`), and the licenses held stay in force.
  """
  @type call_refusal ::
          :forbidden
          | :off
          | :unregistered
          | :no_report
          | :upgrade
          | :replaced
          | {:license_server, Client.error()}

  @typedoc """
  What one "Check now" did: `registration`, the state of the registration that waited, as the
  reading after the poll shows it (`:pending` while it still waits, also when its interval had
  not passed), or `nil` when none waited or a new code replaced it during the poll; `report`, `:answered` when EHOS sent the report and the license server answered,
  or `:none` when no license in force allows one.
  """
  @type refreshed :: %{
          registration: nil | :pending | :registered | :denied | :expired | :failed,
          report: :answered | :none
        }

  @doc """
  Whether the Enterprise feature `feature` is on, from this node's memory and the clock. Called
  only as `enabled?(Features.<name>())` (D-247), to show it: an action that widens access or adds
  something asks `require/2`, whose memory saying on counts for an hour only.
  """
  @spec enabled?(Feature.t()) :: boolean()
  def enabled?(%Feature{} = feature), do: feature |> Feature.name() |> Node.enabled?()

  @doc """
  Whether the Enterprise feature `feature` may widen access or add something now (D-247): `:ok`,
  or the refusal `enterprise_required`, with what its sentence needs
  (`t:enterprise_required/0`) and the feature and its state for the audit record. Called only as
  `require(Features.<name>())`, inside `Ehos.Audit.decide/5` after the capability is checked, with
  `bounded: true`, since a caller who holds the capability can repeat the refusal at will. What
  narrows or protects never asks.

  It reads this node's memory (`node`), as `enabled?/1` does, and no database in the caller's
  process. Memory saying on counts for an hour after the node last read the version of the
  licenses: past that, it waits for a read, and raises if the read fails, as the action would.
  """
  @spec require(Feature.t(), atom()) ::
          :ok | {:error, {:enterprise_required, enterprise_required()}, Audit.entry()}
  def require(%Feature{} = feature, node \\ Node) do
    case Node.feature(feature.name, node) do
      :on -> :ok
      {state, at} -> enterprise_required(feature, state, at)
    end
  end

  @doc """
  Why the Enterprise feature `feature` is off (`t:enterprise_required/0`), or `nil` while it is
  on, for its notice in the console (D-247): `<.enterprise_off>` of `EhosWeb.LicenseComponents`
  asks it with a direct `Features.<name>()` call. A page asks it too, to answer a stopped button with
  the same sentence, or to offer only what needs no license. It reads this node's
  memory as `enabled?/1` does, so it never waits for a read of the licenses' version past
  2 seconds and never fails. The notice says what the refusal of its action would say when the page
  is drawn, with one exception: memory says on more than an hour after the last read of the
  version, and the read fails. Then the page shows the feature on, and its action, which asks
  `require/2`, fails with the read.
  """
  @spec off(Feature.t()) :: enterprise_required() | nil
  def off(%Feature{} = feature) do
    case Node.shown(feature.name) do
      :on -> nil
      {state, at} -> refused(feature, state, at)
    end
  end

  defp enterprise_required(feature, state, at) do
    refused = refused(feature, state, at)

    {:error, {:enterprise_required, refused},
     details: %{"feature" => feature.name, "state" => Atom.to_string(state)}}
  end

  defp refused(feature, state, at) do
    %{
      feature: feature.name,
      label: feature.label,
      state: state,
      date: at && at |> DateTime.from_unix!() |> DateTime.to_date()
    }
  end

  @doc """
  The process that loads the keys and revocations the release carries, read once when the node
  starts, before anything checks a license.
  """
  @spec keys_child() :: Supervisor.child_spec()
  def keys_child, do: Keys.child_spec([])

  @doc """
  The node's processes: the licenses it holds in memory, the calls to the license server, and the
  warnings loop (D-247), when
  `start?` is true, as a release starts them; none when it is false, as in the tests, which start
  their own.
  """
  @spec node_children(boolean()) :: [Supervisor.child_spec()]
  def node_children(true = _start?),
    do: [Node.child_spec([]), Caller.child_spec([]), Warnings.child_spec([])]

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
          :ok = Store.put(license, dropped, scope.person.id, false)

          {:ok, license_reading(license, Queue.in_force(held, now)),
           details: %{"jti" => license.jti, "edition" => Atom.to_string(license.edition)}}
        end
      end,
      # A file refused for its content can be sent again at will (D-169).
      bounded: true
    )
    |> told_forbidden()
    |> node_told()
  end

  # Once the license is committed, so that this node never answers from what it held before.
  defp node_told({:ok, _reading} = installed) do
    :ok = Node.changed()
    installed
  end

  defp node_told(refused), do: refused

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
    ends = Store.ends(now)
    features = Release.current().features()

    %{
      identifier: sub,
      state: Queue.state(licenses, now, ends),
      in_force: in_force && license_reading(in_force, in_force),
      licenses:
        licenses
        |> Enum.sort_by(&{&1.iat, &1.jti}, :desc)
        |> Enum.map(&license_reading(&1, in_force)),
      known_features: Enum.map(features, &Feature.name/1),
      features: Enum.map(features, &feature_reading(&1, licenses, now)),
      server: Server.current().address(),
      registration:
        current_registration(registration_reading(Store.registration(), now), in_force),
      report: report_reading(Store.report()),
      enterprise_request: enterprise_request(Store.enterprise_request(), in_force, licenses, now),
      enterprise: term_reading(term(licenses, now, ends), in_force),
      warning: warning_reading(licenses, now, ends, features),
      lapses:
        licenses
        |> Queue.lapses(now, ends, Enum.map(features, &Feature.name/1))
        |> Enum.map(&%{date: date(&1.ended_at), features: labeled(&1.features, features)})
    }
  end

  defp feature_reading(feature, licenses, now) do
    %{
      name: feature.name,
      label: feature.label,
      on: Queue.enabled?(licenses, feature.name, now)
    }
  end

  defp term_reading(nil, _in_force), do: nil

  defp term_reading(term, in_force) do
    term
    |> Map.merge(%{
      ends_at: DateTime.from_unix!(term.ends_at),
      renewal_from: DateTime.from_unix!(term.renewal_from)
    })
    |> Map.put(:online, online?(in_force))
  end

  # The panel asks for the next period only through the license server, in a report.
  defp online?(%{report: report}) when report != :none, do: Server.current().address() != nil
  defp online?(_in_force), do: false

  # The thresholds at which a person may close the banner: none in the last 7 days, nor on the
  # day of the lapse (D-247).
  @closable [:days_30, :lapsed]

  @doc """
  The warning about the end of the Enterprise license, or `nil`, from what the node `node` holds
  in memory, so each answer of EHOS's API can ask it (D-247). While a warning holds, it waits for
  a read of the licenses' version at most once every 5 seconds, as `banner/2` does, so a renewal
  installed through another node ends it. `node` is the node's own process when `nil`.
  """
  @spec warning(atom() | nil) :: warning_reading() | nil
  def warning(node \\ Node)
  def warning(nil), do: warning(Node)

  def warning(node) do
    now = Clock.unix_now()
    names = Enum.map(Release.current().features(), &Feature.name/1)

    case Node.held_licenses(node, fn {licenses, ends} ->
           Queue.warning(licenses, now, ends, names) != nil
         end) do
      {licenses, ends} -> warning_reading(licenses, now, ends, Release.current().features())
      nil -> nil
    end
  end

  @doc """
  The banner the person of `scope` sees in the console (D-247), or `nil`: the warning while one
  holds, unless the person closed that same warning, with whether they may install a license.
  While a warning holds, it waits for a read of the licenses' version at most once every 5
  seconds, as Home's notice does, so a renewal installed through any node shows at once.
  """
  @spec banner(Scope.t() | nil, atom()) :: banner() | nil
  def banner(scope, node \\ Node)
  def banner(nil, _node), do: nil

  def banner(%Scope{person: person} = scope, node) do
    with {warning, features, now} <- current_warning(node),
         false <- closed?(Store.warning_closed(person.id), warning) do
      %{warning: shown(warning, features, now), manages: allowed?(scope)}
    else
      _none_or_closed -> nil
    end
  end

  @doc """
  Closes, for the person of `scope`, the warning that holds now, from the server's own reading
  (D-247): `:ok`, or `{:error, :not_closable}` when none holds or it may not be closed, in the
  last 7 days before the end and on the day of the lapse. The banner shows again at the next
  threshold, or for a warning that names other features.
  """
  @spec close_warning(Scope.t() | nil, atom()) :: :ok | {:error, :not_closable}
  def close_warning(scope, node \\ Node)

  def close_warning(%Scope{person: %{id: id}}, node) do
    case current_warning(node) do
      {%{threshold: threshold} = warning, _features, now} when threshold in @closable ->
        Store.close_warning(id, warning, now)

      _none_or_not_closable ->
        {:error, :not_closable}
    end
  end

  def close_warning(_scope, _node), do: {:error, :not_closable}

  defp current_warning(node) do
    now = Clock.unix_now()
    features = Release.current().features()
    names = Enum.map(features, &Feature.name/1)

    with {licenses, ends} <-
           Node.held_licenses(node, fn {licenses, ends} ->
             Queue.warning(licenses, now, ends, names) != nil
           end),
         %{} = warning <- Queue.warning(licenses, now, ends, names) do
      {warning, features, now}
    end
  end

  defp closed?(nil, _warning), do: false

  defp closed?(closed, warning) do
    warning.threshold in @closable and closed.ends_at == warning.ends_at and
      closed.threshold == warning.threshold and closed.features == warning.features
  end

  defp warning_reading(licenses, now, ends, features) do
    case Queue.warning(licenses, now, ends, Enum.map(features, &Feature.name/1)) do
      nil -> nil
      warning -> shown(warning, features, now)
    end
  end

  defp shown(warning, features, now) do
    %{
      state: Queue.side(warning.ends_at, now),
      threshold: warning.threshold,
      ends_at: DateTime.from_unix!(warning.ends_at),
      date: date(warning.ends_at),
      days_left: Queue.days_left(warning.ends_at, now),
      closable: warning.threshold in @closable,
      features: labeled(warning.features, features)
    }
  end

  defp labeled(names, features) do
    for feature <- features,
        feature.name in names,
        do: %{name: feature.name, label: feature.label}
  end

  defp date(unix), do: unix |> DateTime.from_unix!() |> DateTime.to_date()

  @doc "How many days before the end of the Enterprise license a renewal opens."
  @spec renewal_days() :: pos_integer()
  def renewal_days, do: EnterpriseTerm.renewal_days()

  @doc """
  What Home says to every person about the end of the Enterprise license: its term while a
  notice applies (`EnterpriseTerm`), else `nil`. It reads what the node `node` holds in memory,
  so a page can ask it on each request: with no notice, no database is read; with one, the
  version at most once every 5 seconds, so a renewal shows at once.
  """
  @spec enterprise_notice(atom()) :: term_reading() | nil
  def enterprise_notice(node \\ Node) do
    now = Clock.unix_now()

    with {licenses, ends} <- Node.held_licenses(node, &notice?(&1, now)),
         %{notice: notice} = term when notice != nil <- term(licenses, now, ends) do
      term_reading(term, Queue.in_force(licenses, now))
    else
      _none -> nil
    end
  end

  defp notice?({licenses, ends}, now),
    do: match?(%{notice: notice} when notice != nil, term(licenses, now, ends))

  defp term(licenses, now, ends),
    do: EnterpriseTerm.of(licenses, now, Queue.enterprise_ended(licenses, now, ends))

  # A registration that brought a license ended when no license is in force any more, as after
  # the license server erased the installation: the installation must register again.
  defp current_registration(%{state: :registered}, nil = _in_force), do: nil
  defp current_registration(registration, _in_force), do: registration

  # The request stands on the licenses the installation holds: with none in force, or once the
  # Enterprise license it brought is revoked, has ended, or is no longer held, it is no longer
  # current. An EE license is held for a day past its end, but the request ends with it.
  defp enterprise_request(_stored, nil = _in_force, _licenses, _now), do: nil
  defp enterprise_request(%{state: nil}, _in_force, _licenses, _now), do: nil

  defp enterprise_request(%{state: :licensed, license: jti} = stored, _in_force, licenses, now) do
    if Enum.any?(licenses, &(&1.jti == jti and &1.exp > now)),
      do: enterprise_reading(stored_state(stored)),
      else: nil
  end

  defp enterprise_request(stored, _in_force, _licenses, _now),
    do: enterprise_reading(stored_state(stored))

  defp stored_state(stored) do
    %{
      id: stored.request_id,
      state: stored.state,
      asked_at: stored.asked_at,
      terms_agreed: stored.terms_agreed,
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
      terms_agreed: state.terms_agreed,
      decide_by: state.decide_by && DateTime.from_unix!(state.decide_by),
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
  the code to enter at the address. With `replaces:`, the user code that the person saw waiting
  or `nil`, a code that another person started since stays, and the start answers `:replaced`
  (`Ehos.Licensing.Registration.start/4`). The other `opts` go to `Ehos.Licensing.Client`.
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
  What "Check now" asks, as a decision of `scope`: first, while a registration waits, a poll for
  its license once its interval has passed; then, while a license in force allows a report, the
  report now. Keeps what the answers bring, and answers the reading after them, with what this
  check did. While a registration waits, no refusal for the report is answered: the reading says
  what is in force. A poll that fails leaves the registration waiting. `opts` go to
  `Ehos.Licensing.Client`.
  """
  @spec refresh(Scope.t() | nil, keyword()) ::
          {:ok, reading(), refreshed()} | {:error, call_refusal()}
  def refresh(scope, opts \\ []) do
    with {:ok, server} <- decided(scope, "license.refresh", &refreshes/0),
         now = Clock.unix_now(),
         poll = Registration.poll(server, now, opts),
         {:ok, report} <- reported(Report.reporting(now), server, now, opts) do
      # The calls take time: a code that ended meanwhile shows as ended.
      reading = reading(Clock.unix_now())
      {:ok, reading, %{registration: polled(poll, reading.registration), report: report}}
    end
  end

  # The registration's state as the reading shows it, so the two agree.
  defp polled(:idle, _registration), do: nil
  defp polled(_waited, %{state: state}), do: state
  defp polled(_waited, nil), do: nil

  defp refreshes do
    case Store.registration() do
      %PendingRegistration{state: :pending} -> :ok
      _none_or_ended -> reports()
    end
  end

  defp reports do
    case Report.reporting(Clock.unix_now()) do
      {:ok, _license} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  # With no license in force that allows a report, only the poll was asked for: the decision
  # above refused the rest while no registration waited.
  defp reported({:ok, _license}, server, now, opts) do
    with :ok <- refreshed(Report.run(server, now, Keyword.put(opts, :force, true))),
         do: {:ok, :answered}
  end

  defp reported({:error, _reason}, _server, _now, _opts), do: {:ok, :none}

  @doc """
  The address of the license server's page to ask for Enterprise, as a decision of `scope`
  (D-251, amended on 20 December 2026): the page's address with a token in its fragment that the
  installation signs, which a person opens once within 10 minutes. The page asks for the
  company's data; the request's state comes in the answers to the reports, as before. The
  installation must report to the license server, or that state could not arrive; it reports every
  15 minutes for the hour after (`Ehos.Licensing.Report`). While it holds an EE license in force,
  the page asks for the next period.
  """
  @spec enterprise_page(Scope.t() | nil) :: {:ok, enterprise_page()} | {:error, call_refusal()}
  def enterprise_page(scope) do
    Audit.decide(
      scope,
      "license.open_enterprise_page",
      [capability: @manage, scope: :platform],
      fn ->
        # D-47: first, before the capability is checked.
        :ok = Authority.lock_bindings(:shared)

        with :ok <- may_install(scope),
             {:ok, server} <- server(),
             :ok <- reports() do
          page = Messages.enterprise_page(Store.identity(), server, Clock.unix_now())

          # The `jti` ties the decision to the token the license server receives; the token
          # itself opens the page, so the record never holds it.
          {:ok, page, details: %{"jti" => page.jti, "exp" => page.exp}}
        end
      end,
      bounded: true
    )
    |> told_forbidden()
    |> page_opened()
  end

  # The token goes in the fragment, which a browser never sends, so no log and no `Referer`
  # carries it.
  # The installation reports every 15 minutes for the hour after, so the request a person sends
  # there shows without a click.
  defp page_opened({:ok, page}) do
    :ok = Report.enterprise_page_opened(Clock.unix_now())
    {:ok, %{url: page.url, expires_at: DateTime.from_unix!(page.exp)}}
  end

  defp page_opened(refused), do: refused

  defp refreshed({:sent, :ok}), do: :ok
  defp refreshed({:sent, error}), do: {:error, {:license_server, error}}
  defp refreshed(reason), do: {:error, reason}

  defp called({:ok, value}), do: {:ok, value}
  defp called({:error, :replaced}), do: {:error, :replaced}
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
  person who opens the console may be told. The caller reads no database, so a page can ask it on
  each request; a license revoked or dropped through this node counts no more once the writer has
  told the node, or, when the reload takes longer than the writer's 2 seconds or fails, once that
  reload or a later one succeeds;
  through another node, once a question with a read due has had the version read, as for
  `enabled?/1`. An installation with
  no license server holds its licenses from files by choice, so it waits for nothing.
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
