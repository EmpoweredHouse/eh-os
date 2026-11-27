defmodule Ehos.DataAccess do
  @moduledoc """
  Opens, lists and ends a person's database sessions on an application's data (D-116, D-171):
  the one function the console, EHOS's API and `ehosctl` share.

  Opening one decides it in D-116's order: the caller is a person; they hold `ehos.data.read`, or
  `ehos.data.write` for writing, at the application × environment, and in a production
  environment from a role binding there of `ehos.data_reader` or `ehos.data_writer` whose end has
  not passed (D-149, D-203); they have no other session open there; they
  opened fewer than 10 in the last hour; and the instance's sessions, with this one, take no
  more than its sessions' share of connections, each counted at its role's limit of 3 (D-149).
  It keeps the session and records it as `data.session.open` under one lock, then, outside it,
  writes its `EhosSession` and waits for the operator to say the role is applied. Past a bound
  longer than CloudNativePG's 30 seconds, the session is ended, recorded so, and refused
  (D-177). The request carries the verifier of a password the person's client made, never a
  password; EHOS keeps it until the session ends, and asks OpenBao nothing.

  Ending one sets its object's end to now and records `data.session.end`. Its person may end it,
  and so may whoever holds `ehos.role_binding.manage` at a scope that contains it. The
  governance plane deletes the object once the operator says its role is dropped
  (`observed/1`), and the session counts in its instance's share until then.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Applications,
      Ehos.Audit,
      Ehos.Authority,
      Ehos.Console,
      Ehos.Environments,
      Ehos.Repo,
      Ehos.Resources
    ],
    exports: [GatewayTokens, Session, Settings, Watch]

  import Ecto.Query, warn: false

  require Logger

  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Applications
  alias Ehos.Applications.Application
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Authority.RoleBinding
  alias Ehos.DataAccess.{Cluster, Session, Settings, Tunnel, Watch}
  alias Ehos.Environments
  alias Ehos.Environments.Environment
  alias Ehos.Repo
  alias Ehos.Resources
  alias Ehos.Resources.Resource

  @read Authority.capability!("ehos.data.read")
  @write Authority.capability!("ehos.data.write")
  @manage Authority.capability!("ehos.role_binding.manage")

  # D-116: eight hours at most, unless the chart sets less.
  @default_max_ttl 28_800
  # D-203: a role binding to a production environment's data lasts a day unless its binder gives
  # another time, at most 7 days unless the chart sets another, and never more than 90 days.
  @default_binding_duration 86_400
  @default_max_binding_duration 604_800
  @max_binding_duration 7_776_000
  # Fixed, never the value: the variable may hold more than this module reads.
  @access_shape "EHOS_DATA_ACCESS must be a JSON object of maxSessionTtl and productionBinding"
  # D-116: a session lasts an hour unless asked otherwise, and at least a minute.
  @default_ttl 3_600
  @min_ttl 60
  # The user's decision on #1606: each opening costs the instance a reconcile of its roles.
  @per_hour 10
  # D-171: a session's role takes at most 3 connections, which its instance's share counts.
  @connections_per_session 3
  # D-149: a session's key, at most as long as the kind's schema takes it.
  @max_public_key 1_024
  # The governance plane's clock and the API server's may differ: an end at the ceiling is written
  # this much inside it, which the admission policy measures from the object's creation.
  @clock_margin 10
  # An object or a row the other has not caught up with yet is left alone this long: a row commits
  # before its object is written, and an object may outlive a create that timed out.
  @settle_seconds 60
  # An arbitrary key for PostgreSQL's advisory locks, "EHDA" in ASCII, with what each names.
  @lock 0x45484441
  @role_alphabet ~c"abcdefghijklmnopqrstuvwxyz0123456789"
  # D-149: a slot neither reported open nor reported closed for this long lapses, so a replica that
  # died, or a tunnel that never registered, holds none. The governance plane's clock alone
  # measures it.
  @tunnel_lapse_seconds 30
  @instance_port 5432
  @database "apps"

  @typedoc "Why a call was refused."
  @type refusal ::
          :forbidden
          | :not_found
          | :not_a_person
          | :already_open
          | :already_ended
          | :too_many_sessions
          | :instance_full
          | :no_database
          | :outside_installation
          | :not_listed
          | :not_applied
          | :cluster_refused
          | :ehos_unavailable
          | {:session_refused, String.t()}
          | {:invalid, String.t(), String.t()}
          | {:binding_ends, DateTime.t()}

  @typedoc """
  What opening a session asks for, as the API's body says it: `"level"`, `"read"` or `"write"`;
  `"verifier"`, the SCRAM-SHA-256 verifier of the password the client made; `"publicKey"`, the
  session's public key in base64 (D-149); and optionally `"ttl"`, its lifetime in seconds.
  """
  @type request :: %{optional(String.t()) => term()}

  @doc "The most sessions a person opens in an hour, whatever happened to them."
  @spec per_hour() :: pos_integer()
  def per_hour, do: @per_hour

  @doc "The connections a session counts for in its instance's share: its role's limit (D-171)."
  @spec connections_per_session() :: pos_integer()
  def connections_per_session, do: @connections_per_session

  @doc """
  The longest a session may last, in seconds: the chart's `dataAccess.maxSessionTtl`, as
  `config/runtime.exs` read it with `from_env!/1`.
  """
  @spec max_ttl() :: pos_integer()
  def max_ttl,
    do: :ehos |> Elixir.Application.fetch_env!(__MODULE__) |> Keyword.fetch!(:max_session_ttl)

  @doc """
  The settings the chart gives: `EHOS_DATA_ACCESS`, `{"maxSessionTtl": <seconds>,
  "productionBinding": {"defaultDuration": <seconds>, "maxDuration": <seconds>}}`: the longest a
  session lasts, from one hour to eight, eight when it is unset; and how long a role binding of
  `ehos.data_reader` or `ehos.data_writer` in a production environment lasts when its binder gives
  no time, and at most, each whole hours, the maximum from one hour to 90 days and the default from
  one hour to the maximum, 24 hours and 7 days when unset (D-203). `EHOS_DATA_NAMESPACE`, the
  instances' namespace, `ehos-data` when unset; and `EHOS_DATA_CA_FILE`, the data CA's certificate
  the chart mounts, none when unset (D-179). Raises `ArgumentError` on a value it cannot read, so
  the governance plane does not start on one.
  """
  @spec from_env!(%{String.t() => String.t()}) :: [
          max_session_ttl: pos_integer(),
          production_binding: Settings.production_binding(),
          data_namespace: String.t(),
          data_ca_file: String.t() | nil,
          gateway_ca_file: String.t() | nil
        ]
  def from_env!(env) do
    access = access!(env["EHOS_DATA_ACCESS"])

    [
      max_session_ttl: max_ttl!(access["maxSessionTtl"]),
      production_binding: production_binding!(access["productionBinding"]),
      data_namespace: present(env["EHOS_DATA_NAMESPACE"]) || "ehos-data",
      data_ca_file: present(env["EHOS_DATA_CA_FILE"]),
      gateway_ca_file: present(env["EHOS_GATEWAY_CA_FILE"])
    ]
  end

  defp access!(value) do
    case Jason.decode(value || "{}") do
      {:ok, access} when is_map(access) ->
        unknown!(Map.keys(access) -- ["maxSessionTtl", "productionBinding"])
        access

      _other ->
        raise ArgumentError, @access_shape
    end
  end

  # A key misspelled would leave its setting at the default with no word.
  defp unknown!([]), do: :ok

  defp unknown!(_keys), do: raise(ArgumentError, @access_shape)

  defp max_ttl!(nil), do: @default_max_ttl
  defp max_ttl!(ttl) when is_integer(ttl) and ttl in 3_600..@default_max_ttl//1, do: ttl

  defp max_ttl!(_ttl),
    do:
      raise(
        ArgumentError,
        "EHOS_DATA_ACCESS: maxSessionTtl must be a whole number of seconds from 3600 to 28800"
      )

  defp production_binding!(nil),
    do: %{
      default_duration: @default_binding_duration,
      max_duration: @default_max_binding_duration
    }

  defp production_binding!(%{"defaultDuration" => default, "maxDuration" => max} = given)
       when map_size(given) == 2 and is_integer(max) and max in 3_600..@max_binding_duration//1 and
              rem(max, 3_600) == 0 and is_integer(default) and default in 3_600..max//1 and
              rem(default, 3_600) == 0,
       do: %{default_duration: default, max_duration: max}

  defp production_binding!(_given),
    do:
      raise(
        ArgumentError,
        "EHOS_DATA_ACCESS: productionBinding must give defaultDuration and maxDuration in " <>
          "whole hours as seconds, maxDuration from 3600 to 7776000 and defaultDuration from " <>
          "3600 to maxDuration"
      )

  defp present(""), do: nil
  defp present(value), do: value

  ## Opening

  @doc """
  Opens a database session for the person in `scope` on `application` in `environment`, both by
  name, as `request` asks, and answers once its role is applied, with the session.

  A refusal is recorded and writes no object. A session whose object the cluster does not take is
  ended, recorded so, and refused `:cluster_refused`. A session whose role is not applied within the
  watch's bound, or that the operator ends before it applies, is ended and recorded so, and
  refused `:not_applied` or `{:session_refused, message}`. `opts` takes `watch:`, the
  `Ehos.DataAccess.Watch` to wait through, `Ehos.DataAccess.Watch` unless given.
  """
  @spec open(Scope.t() | nil, String.t(), String.t(), request(), keyword()) ::
          {:ok, Session.t()} | {:error, refusal()}
  def open(scope, application, environment, request, opts \\ []) when is_map(request) do
    watch = Keyword.get(opts, :watch, Watch)
    given = given(application, environment, request)

    # An agent first, then someone who may open nowhere: neither is told whether a name exists.
    with {:ok, person} <- person(scope, "data.session.open", given),
         :ok <- somewhere(scope, "data.session.open", given),
         {:ok, app, env} <- found(scope, application, environment, "data.session.open", given),
         at = {:application, app.id, env.id},
         # The capability first: a level that is not one is told only to whoever may open there.
         :ok <- may(scope, person, asked_capability(request), env, at, given),
         {:ok, level, capability} <- level(scope, request, given),
         entry = [capability: capability, scope: at, subject_id: person.id, details: given],
         {:ok, asked} <- valid(scope, entry, request, level) do
      decided = fn -> open_decided(person, app, env, capability, asked) end

      # D-145: a person looping on a refusal is refused all the same, unrecorded past its bound.
      watch
      |> Watch.admitted(person.id, fn ->
        Audit.decide(scope, "data.session.open", entry, decided, bounded: true)
      end)
      |> admitted()
      |> told_forbidden()
      |> written(app, env)
      |> waited(watch)
    end
  end

  defp admitted(:unavailable), do: {:error, :ehos_unavailable}
  defp admitted(result), do: result

  defp open_decided(person, app, env, capability, asked) do
    at = {:application, app.id, env.id}
    # The session's end counts from its opening, read before its role binding's end is compared.
    now = DateTime.utc_now()

    with {:ok, binding} <- still_may(person, capability, env, at),
         {:ok, ends} <- session_end(binding, asked.ttl, now),
         :ok <- locked(app.id, env.id, person.id),
         {:ok, resource} <- instance(env, app),
         :ok <- locked_instance(resource),
         :ok <- none_open(person, app, env),
         :ok <- within_hour(person),
         :ok <- room(resource) do
      session = inserted(person, app, env, resource, asked, ends, now)

      {:ok, session,
       details:
         Map.merge(
           %{
             "role" => session.role,
             "resource" => resource.name,
             "expires_at" => DateTime.to_iso8601(session.expires_at)
           },
           binding_details(binding)
         )}
    end
  end

  # D-203: the earliest of the time asked, the session maximum less its margin, and the end of the
  # role binding it is held through less the margin, as `{expires_at, ends_with_role_binding}`.
  # Less than a minute of it left is refused, recorded with the role binding.
  defp session_end(binding, ttl, now) do
    asked = DateTime.add(now, min(ttl, max_ttl() - @clock_margin), :second)
    bound_end(binding, asked, now)
  end

  defp bound_end(nil, asked, _now), do: {:ok, {asked, false}}

  defp bound_end(%RoleBinding{expires_at: binding_end} = binding, asked, now) do
    bound = within_binding(binding_end)

    cond do
      DateTime.diff(bound, now, :second) < @min_ttl ->
        {:error, {:binding_ends, binding_end}, details: binding_details(binding)}

      DateTime.compare(bound, asked) == :lt ->
        {:ok, {bound, true}}

      true ->
        {:ok, {asked, false}}
    end
  end

  # A role binding's end less the clock margin, to the microsecond as a session's end is kept.
  defp within_binding(binding_end),
    do: DateTime.add(binding_end, -@clock_margin * 1_000_000, :microsecond)

  # D-203: the record of an opening in production names the role binding it is held through.
  defp binding_details(nil), do: %{}

  defp binding_details(%RoleBinding{} = binding),
    do: %{
      "role_binding" => binding.id,
      "role_binding_expires_at" => DateTime.to_iso8601(binding.expires_at),
      "role_binding_reason" => binding.reason
    }

  defp found(scope, application, environment, action, given) do
    with %Application{} = app <- named_application(application),
         %Environment{} = env <- named_environment(environment) do
      {:ok, app, env}
    else
      _missing -> unknown(scope, action, given)
    end
  end

  defp named_application(name) when is_binary(name),
    do: Applications.get_application_by_name(name)

  defp named_application(_name), do: nil

  defp named_environment(name) when is_binary(name),
    do: Environments.get_environment_by_name(name)

  defp named_environment(_name), do: nil

  # D-195: whoever may open or manage sessions nowhere is refused with one row whatever the name
  # or id names: `ehos.data.read`, no scope, and what they sent. So their own activity tells them
  # nothing of what exists (#1827).
  defp somewhere(scope, action, given) do
    if Authority.holds_any?(principal(scope), [@read, @manage]),
      do: :ok,
      else: refused(scope, action, capability: @read, details: given)
  end

  # Asked after `somewhere/3`: the caller may open or manage sessions somewhere, so is told what is
  # missing.
  defp unknown(scope, action, given) do
    _recorded =
      Audit.recordable_refusal?(scope, action, :decision) and
        Audit.refused(scope, action, :not_found, details: given)

    {:error, :not_found}
  end

  # D-116: a session is a person's; an agent or a deployment identity is refused.
  defp person(%Scope{person: %Person{} = person}, _action, _given), do: {:ok, person}

  defp person(%Scope{person: %{}} = scope, action, given) do
    _recorded =
      Audit.recordable_refusal?(scope, action, :capability) and
        Audit.refused(scope, action, :not_a_person, capability: @read, details: given)

    {:error, :not_a_person}
  end

  defp person(scope, action, given), do: refused(scope, action, capability: @read, details: given)

  defp asked_capability(%{"level" => "write"}), do: @write
  defp asked_capability(_request), do: @read

  defp level(_scope, %{"level" => "read"}, _given), do: {:ok, :read, @read}
  defp level(_scope, %{"level" => "write"}, _given), do: {:ok, :write, @write}

  defp level(scope, _request, given),
    do: invalid(scope, [capability: @read, details: given], "level", "read or write")

  defp may(scope, person, capability, env, at, given) do
    if holds?(person, capability, env, at),
      do: :ok,
      else: refused(scope, "data.session.open", capability: capability, scope: at, details: given)
  end

  # D-47: asked again under the bindings' lock, taken first, so a binding removed since `may/6`
  # asked, or being removed, is seen (#553).
  defp still_may(person, capability, env, at) do
    :ok = Authority.lock_bindings(:shared)

    case held_through(person, capability, env, at) do
      {:held, binding} -> {:ok, binding}
      :none -> {:error, :missing_capability}
    end
  end

  defp holds?(person, capability, env, at), do: held_through(person, capability, env, at) != :none

  # D-149, D-203: in production, only a role binding of the two data roles at that application ×
  # environment counts, and the one whose end is latest is the one the session is held through.
  # Elsewhere no role binding sets an end.
  defp held_through(person, capability, %Environment{type: :production}, at) do
    case Authority.holding_by_name(person, capability, at) do
      %RoleBinding{} = binding -> {:held, binding}
      nil -> :none
    end
  end

  defp held_through(person, capability, %Environment{}, at) do
    if Authority.allowed?(person, capability, at), do: {:held, nil}, else: :none
  end

  defp valid(scope, entry, request, level) do
    with {:ok, ttl} <- ttl(request["ttl"]),
         :ok <- verifier(request["verifier"]),
         :ok <- public_key(request["publicKey"]) do
      {:ok,
       %{
         level: level,
         ttl: ttl,
         verifier: request["verifier"],
         public_key: request["publicKey"]
       }}
    else
      {:invalid, field, rule} -> invalid(scope, entry, field, rule)
    end
  end

  defp ttl(nil), do: {:ok, min(@default_ttl, max_ttl())}

  defp ttl(ttl) when is_integer(ttl) do
    if ttl in @min_ttl..max_ttl()//1,
      do: {:ok, ttl},
      else: {:invalid, "ttl", ttl_rule()}
  end

  defp ttl(_ttl), do: {:invalid, "ttl", ttl_rule()}

  defp ttl_rule, do: "a whole number of seconds from #{@min_ttl} to #{max_ttl()}"

  # D-171: exactly a SCRAM-SHA-256 verifier, nothing before or after it; a password in clear would
  # be hashed by CloudNativePG as one.
  defp verifier(value) do
    if Ehos.Cluster.scram_verifier?(value),
      do: :ok,
      else:
        {:invalid, "verifier",
         "a SCRAM-SHA-256 verifier of the password your client made, never the password"}
  end

  # D-179: an ECDSA P-256 key as its SubjectPublicKeyInfo in base64, which a gateway's tunnel can
  # be opened with; no other, so no session is opened that no tunnel could use.
  defp public_key(value) when is_binary(value) and byte_size(value) <= @max_public_key do
    case EhosTunnel.Key.decode_public_key(value) do
      {:ok, _der} -> :ok
      {:error, _reason} -> {:invalid, "publicKey", public_key_rule()}
    end
  end

  defp public_key(_value), do: {:invalid, "publicKey", public_key_rule()}

  defp public_key_rule,
    do: "the session's ECDSA P-256 public key, its SubjectPublicKeyInfo in base64 (D-179)"

  defp invalid(scope, entry, field, rule) do
    _recorded =
      Audit.recordable_refusal?(scope, "data.session.open", :decision) and
        Audit.refused(scope, "data.session.open", :invalid,
          capability: entry[:capability],
          scope: entry[:scope],
          details: Map.put(entry[:details] || %{}, "field", field)
        )

    {:error, {:invalid, field, rule}}
  end

  # The application × environment's, so a deployment there waits for an opening and an opening
  # for it; the person's, so their limits are counted once at a time.
  defp locked(application_id, environment_id, person_id) do
    _locked = lock("session:#{application_id}:#{environment_id}")
    _locked = lock("person:#{person_id}")
    :ok
  end

  defp locked_instance(%Resource{id: id}) do
    _locked = lock("resource:#{id}")
    :ok
  end

  defp lock(key),
    do: Repo.query!("SELECT pg_advisory_xact_lock($1, hashtext($2))", [@lock, key])

  @doc """
  Takes the lock opening and ending a session on `application_id` × `environment_id` take, in
  the caller's transaction. Opening and ending take `Ehos.Authority.lock_bindings/1` before it,
  and a deployment its own locks; nothing takes them after it, so none waits for another while
  holding what it needs. An opening then reads its instance's row `FOR SHARE`
  (`Ehos.Resources.locked_listed/1`), which only the register of the chart's list holds
  exclusively, for a few seconds of an upgrade, taking none of these locks.
  """
  @spec lock_application_environment(Ecto.UUID.t(), Ecto.UUID.t()) :: :ok
  def lock_application_environment(application_id, environment_id) do
    _locked = lock("session:#{application_id}:#{environment_id}")
    :ok
  end

  # The application's own binding there, which its deployment used: the instance and the schema
  # whose groups the session joins. An instance the chart no longer lists keeps the pg_hba its
  # last listing wrote, which may admit a session's role from any pod (#1817), and the data relay
  # no longer reaches it: no session is opened there. It is read again under a lock, so a register
  # that marks it not listed waits for this opening, whose session its watch then ends, or is seen.
  defp instance(env, app) do
    case Resources.used_binding(env, app, "postgres") do
      nil ->
        {:error, :no_database}

      %{resource: %Resource{provider: "cloudnativepg"} = resource} ->
        Resources.locked_listed(resource)

      %{resource: %Resource{}} ->
        {:error, :outside_installation}
    end
  end

  defp none_open(person, app, env) do
    if Repo.exists?(
         from s in Session,
           where:
             s.person_id == ^person.id and s.application_id == ^app.id and
               s.environment_id == ^env.id and is_nil(s.ended_at)
       ),
       do: {:error, :already_open},
       else: :ok
  end

  defp within_hour(person) do
    since = DateTime.add(DateTime.utc_now(), -3_600, :second)

    opened =
      Repo.aggregate(
        from(s in Session, where: s.person_id == ^person.id and s.opened_at > ^since),
        :count
      )

    if opened < @per_hour, do: :ok, else: {:error, :too_many_sessions}
  end

  # D-149: a session counts until its object is gone, whether it ended or not.
  defp room(%Resource{id: id, session_connections: share}) do
    counted =
      Repo.aggregate(
        from(s in Session, where: s.resource_id == ^id and is_nil(s.gone_at)),
        :count
      )

    if (counted + 1) * @connections_per_session <= share,
      do: :ok,
      else: {:error, :instance_full}
  end

  defp inserted(person, app, env, resource, asked, {expires_at, ends_with_role_binding}, now) do
    Repo.insert!(%Session{
      person_id: person.id,
      application_id: app.id,
      environment_id: env.id,
      resource_id: resource.id,
      level: asked.level,
      role: role_name(),
      verifier: asked.verifier,
      public_key: asked.public_key,
      opened_at: now,
      expires_at: expires_at,
      ends_with_role_binding: ends_with_role_binding
    })
  end

  defp role_name do
    suffix =
      for byte <- :binary.bin_to_list(:crypto.strong_rand_bytes(20)),
          into: "",
          do: <<Enum.at(@role_alphabet, rem(byte, 36))>>

    "ehos_s_" <> suffix
  end

  # The object is written once the decision has committed, outside its locks, so openings on one
  # instance write theirs at once and CloudNativePG takes them together (D-177). One the API
  # server refuses ends the session, recorded so, and moves the end of an object it may have
  # stored all the same, as after a timeout. A session ended while its object was written, as by
  # a deployment, has its object's end moved then, and is answered as ended.
  defp written({:ok, %Session{} = session}, app, env) do
    case create(session, app, env) do
      :ok -> still_open(Repo.get(Session, session.id) || session)
      {:error, describe} -> not_written(session, describe)
    end
  end

  defp written(refused, _app, _env), do: refused

  defp still_open(%Session{ended_at: %DateTime{}} = ended) do
    _moved = end_object(ended)
    {:error, :already_ended}
  end

  defp still_open(session), do: {:ok, session}

  defp not_written(session, describe) do
    case finish(session, :refused, Scope.governance(), %{"cluster" => describe}) do
      {:ok, ended} -> end_object(ended)
      {:error, :already_ended} -> :ok
    end

    {:error, :cluster_refused}
  end

  defp create(session, app, env) do
    spec = %{
      "application" => app.name,
      "environment" => env.name,
      "level" => Atom.to_string(session.level),
      "role" => session.role,
      "verifier" => session.verifier,
      "publicKey" => session.public_key,
      "end" => session.expires_at |> DateTime.truncate(:second) |> DateTime.to_iso8601()
    }

    case Cluster.current().create_session(Session.object_name(session), spec) do
      :ok ->
        :ok

      {:error, reason} ->
        Logger.warning("Writing a session's object failed: #{Ehos.Cluster.describe(reason)}")
        {:error, Ehos.Cluster.describe(reason)}
    end
  end

  # Outside the lock and the transaction (D-171): one watch serves every request that waits.
  defp waited({:ok, %Session{} = session}, watch) do
    case Watch.await(watch, Session.object_name(session)) do
      :applied ->
        still_open(applied(session))

      {:ended, reason, message} ->
        _ended =
          finish(session, operator_end(reason, session), Scope.governance(), %{
            "operator_reason" => reason
          })

        {:error, {:session_refused, message}}

      :timeout ->
        _ended = finish(session, :not_applied, Scope.governance(), %{})
        {:error, :not_applied}

      :unavailable ->
        _ended = finish(session, :not_applied, Scope.governance(), %{})
        {:error, :ehos_unavailable}
    end
  end

  defp waited(refused, _watch), do: refused

  defp applied(%Session{id: id} = session) do
    now = DateTime.utc_now()

    _updated =
      Repo.update_all(
        from(s in Session, where: s.id == ^id and is_nil(s.applied_at) and is_nil(s.ended_at)),
        set: [applied_at: now, updated_at: now]
      )

    Repo.get(Session, id) || %{session | applied_at: now}
  end

  ## Reading

  @doc """
  The open sessions, opening ones among them, on `application` in `environment`, newest first:
  for whoever holds `ehos.role_binding.manage` there, every one; for anyone else, their own.
  """
  @spec list(Scope.t() | nil, String.t(), String.t()) ::
          {:ok, [Session.t()]} | {:error, :forbidden | :not_found}
  def list(scope, application, environment) do
    given = given(application, environment, %{})

    with :ok <- somewhere(scope, "data.session.read", given),
         {:ok, app, env} <- found(scope, application, environment, "data.session.read", given) do
      listed(scope, open_sessions(scope, app, env), {:application, app.id, env.id}, given)
    end
  end

  defp listed(scope, :none, at, given),
    do: refused(scope, "data.session.read", capability: @manage, scope: at, details: given)

  defp listed(_scope, {_whose, sessions}, _at, _given), do: {:ok, sessions}

  @doc """
  The open sessions on `application` in `environment` that `list/3` lists for `scope`, and whose:
  `:every` session for whoever manages role bindings there, their `:own` for a person who may open
  one anywhere, `:none` for anyone else. It records nothing, so the console asks it before it
  shows the list, and says only what `list/3` would answer.
  """
  @spec open_sessions(Scope.t() | nil, Application.t(), Environment.t()) ::
          {:every | :own, [Session.t()]} | :none
  def open_sessions(scope, %Application{id: application_id}, %Environment{id: environment_id}) do
    query =
      from s in Session,
        where: s.application_id == ^application_id and s.environment_id == ^environment_id,
        where: is_nil(s.ended_at),
        order_by: [desc: s.opened_at]

    case listing(principal(scope), {:application, application_id, environment_id}) do
      :none -> :none
      :every -> {:every, Repo.all(query)}
      {:own, person_id} -> {:own, Repo.all(from s in query, where: s.person_id == ^person_id)}
    end
  end

  # Whose sessions there `principal` may list: every one's for whoever manages role bindings
  # there, their own for a person who may open one anywhere, and nobody's otherwise. Each listed
  # session is one they may also end (`may_see/3`).
  defp listing(principal, at) do
    cond do
      Authority.allowed?(principal, @manage, at) ->
        :every

      match?(%Person{}, principal) and Authority.scopes(principal, @read) != [] ->
        {:own, principal.id}

      true ->
        :none
    end
  end

  @doc "The person's own sessions that are open or opening, newest first."
  @spec mine(Scope.t() | nil) :: [Session.t()]
  def mine(%Scope{person: %Person{id: id}}) do
    Repo.all(
      from s in Session,
        where: s.person_id == ^id and is_nil(s.ended_at),
        order_by: [desc: s.opened_at],
        preload: [:application, :environment]
    )
  end

  def mine(_scope), do: []

  @doc """
  The session with `id`, for its person or whoever holds `ehos.role_binding.manage` at its
  application × environment, ended or not, with its application and environment.
  """
  @spec get(Scope.t() | nil, term()) :: {:ok, Session.t()} | {:error, :forbidden | :not_found}
  def get(scope, id) do
    with {:ok, session} <- session(scope, id, "data.session.read"),
         :ok <- may_see(scope, session, "data.session.read") do
      {:ok, Repo.preload(session, [:application, :environment])}
    end
  end

  # D-195: a session's own person is given it, whatever they hold now. Anyone else is asked
  # `somewhere/3` first, so a session that is not theirs and an id that names no session are one
  # refusal to someone who may open or manage sessions nowhere; to anyone else, an id that names
  # no session is refused as a name that is not (`unknown/3`).
  defp session(scope, id, action),
    do: looked_up(scope, session(id), action, %{"session" => Audit.given(id)})

  defp looked_up(scope, %Session{} = session, action, given) do
    if own?(scope, session),
      do: {:ok, session},
      else: someone_elses(scope, session, action, given)
  end

  defp looked_up(scope, nil, action, given) do
    with :ok <- somewhere(scope, action, given), do: unknown(scope, action, given)
  end

  defp someone_elses(scope, session, action, given) do
    with :ok <- somewhere(scope, action, given), do: {:ok, session}
  end

  defp own?(scope, %Session{person_id: person_id}),
    do: match?(%Person{id: ^person_id}, principal(scope))

  # Only the text form: Ecto.UUID.cast/1 also takes any 16 bytes as a UUID's raw form.
  defp session(id) when is_binary(id) and byte_size(id) == 36 do
    case Ecto.UUID.cast(id) do
      {:ok, uuid} -> Repo.get(Session, uuid)
      :error -> nil
    end
  end

  defp session(_id), do: nil

  defp may_see(scope, session, action) do
    principal = principal(scope)
    at = {:application, session.application_id, session.environment_id}

    cond do
      match?(%Person{}, principal) and principal.id == session.person_id ->
        :ok

      Authority.allowed?(principal, @manage, at) ->
        :ok

      # D-195: no subject, since the refusal shows in the caller's own activity, labelled, and the
      # caller may not know whose the session is.
      true ->
        refused(scope, action,
          capability: @manage,
          scope: at,
          details: %{"session" => session.id}
        )
    end
  end

  ## Ending

  @doc """
  Ends the session with `id` now, for its person or whoever holds `ehos.role_binding.manage` at
  its application × environment: its row ends, its verifier is removed, the end is recorded as
  `data.session.end`, and its object's end moves to now, so the operator ends its role.
  """
  @spec end_session(Scope.t() | nil, term()) :: {:ok, Session.t()} | {:error, refusal()}
  def end_session(scope, id) do
    with {:ok, session} <- session(scope, id, "data.session.end"),
         :ok <- may_see(scope, session, "data.session.end") do
      at = {:application, session.application_id, session.environment_id}

      entry = [
        capability: @manage,
        scope: at,
        subject_id: session.person_id,
        details: %{"session" => session.id}
      ]

      scope
      |> Audit.decide("data.session.end", entry, fn -> end_decided(scope, session) end,
        bounded: true
      )
      |> told_forbidden()
      |> tap(&ended_object/1)
    end
  end

  defp end_decided(scope, session) do
    :ok = Authority.lock_bindings(:shared)
    :ok = lock_application_environment(session.application_id, session.environment_id)

    with :ok <- may_still(scope, session),
         {:ok, ended} <- ended_row(session.id, :ended, principal(scope)) do
      {:ok, ended, details: end_details(ended, %{})}
    end
  end

  defp may_still(scope, session) do
    principal = principal(scope)
    at = {:application, session.application_id, session.environment_id}

    if (match?(%Person{}, principal) and principal.id == session.person_id) or
         Authority.allowed?(principal, @manage, at),
       do: :ok,
       else: {:error, :missing_capability}
  end

  # The row ends once: a row already ended is left as it is.
  defp ended_row(id, reason, by) do
    now = DateTime.utc_now()

    case Repo.update_all(
           from(s in Session, where: s.id == ^id and is_nil(s.ended_at), select: s),
           set: [
             ended_at: now,
             end_reason: reason,
             ended_by_id: by && by.id,
             verifier: nil,
             updated_at: now
           ]
         ) do
      {1, [ended]} -> {:ok, ended}
      {0, _none} -> {:error, :already_ended}
    end
  end

  defp end_details(session, more) do
    Map.merge(
      %{
        "role" => session.role,
        "reason" => Atom.to_string(session.end_reason),
        "ended_at" => DateTime.to_iso8601(session.ended_at)
      },
      more
    )
  end

  defp ended_object({:ok, %Session{} = session}), do: end_object(session)
  defp ended_object(_refused), do: :ok

  # The kind takes an end only earlier than it was: one past its expiry is left at its expiry.
  defp end_object(%Session{} = session) do
    at = Enum.min([session.ended_at || DateTime.utc_now(), session.expires_at], DateTime)

    case Cluster.current().end_session(Session.object_name(session), at) do
      :ok ->
        :ok

      {:error, reason} ->
        # The watch's next pass moves the object's end again (`reconcile/1`).
        Logger.warning(
          "Ending the session #{session.role}'s object failed: #{Ehos.Cluster.describe(reason)}"
        )
    end
  end

  @doc """
  Ends every open session on `application_id` × `environment_id` for a deployment there, the one
  with `deployment_id`, inside the deployment's decision and its transaction (D-149): each row
  ends as `:deployment`, recorded as `data.session.end` by `scope`. Nothing is written to the
  cluster here, inside a transaction that may roll back: the watch moves each ended row's object
  end at its next pass (`reconcile/2`), and the operator ends every session's role on the binding
  before the deployment's spec is applied, and refuses a new session until it is available
  (`Ehos.Operator.DeploymentController.SessionsFirst`).
  """
  @spec end_for_deployment(Scope.t(), Ecto.UUID.t(), Ecto.UUID.t(), Ecto.UUID.t()) :: :ok
  def end_for_deployment(scope, application_id, environment_id, deployment_id) do
    :ok = lock_application_environment(application_id, environment_id)

    Repo.all(
      from s in Session,
        where:
          s.application_id == ^application_id and s.environment_id == ^environment_id and
            is_nil(s.ended_at)
    )
    |> Enum.each(&ended_for_deployment(&1, scope, deployment_id))
  end

  defp ended_for_deployment(session, scope, deployment_id) do
    at = {:application, session.application_id, session.environment_id}

    with {:ok, ended} <- ended_row(session.id, :deployment, nil) do
      _event =
        Audit.allowed!(scope, "data.session.end",
          scope: at,
          subject_id: session.person_id,
          details: end_details(ended, %{"deployment_id" => deployment_id})
        )

      :ok
    end
  end

  # A session ended by EHOS itself, not by a person's request: the wait, the operator, a
  # deployment. Recorded once, by whichever replica ends its row.
  defp finish(%Session{} = session, reason, scope, details) do
    case finish_row(session, reason, scope, details) do
      {:ok, ended} ->
        _ = if reason != :refused, do: end_object(ended)
        {:ok, ended}

      {:error, :already_ended} ->
        {:error, :already_ended}
    end
  end

  # The row's end and its record alone; the object's end is the caller's, or the watch's.
  defp finish_row(%Session{} = session, reason, scope, details) do
    at = {:application, session.application_id, session.environment_id}
    Repo.transact(fn -> finished(session, reason, scope, at, details) end)
  end

  defp finished(session, reason, scope, at, details) do
    with {:ok, ended} <- ended_row(session.id, reason, nil) do
      _event =
        Audit.allowed!(scope, "data.session.end",
          scope: at,
          subject_id: session.person_id,
          details: end_details(ended, details)
        )

      {:ok, ended}
    end
  end

  @doc """
  What a client needs to reach `session` (D-179), none of it a secret: the gateway's URL for its
  tunnels and their subprotocol, and the instance's host name, port and database, with the
  session's role as its user and the schema of the application's own binding on that instance,
  whose groups the role joins, for the client's `search_path`. The schema is `nil` when that
  binding is gone. `session` has its resource loaded or is loaded here.
  """
  @spec connection(Session.t()) :: %{
          tunnel: %{url: String.t(), protocol: String.t()},
          database: %{
            host: String.t(),
            port: pos_integer(),
            name: String.t(),
            user: String.t(),
            schema: String.t() | nil
          }
        }
  def connection(%Session{} = session) do
    %Session{resource: resource} = Repo.preload(session, :resource)

    %{
      tunnel: %{
        url: EhosTunnel.Protocol.url(gateway_base(), session.id),
        protocol: EhosTunnel.Protocol.subprotocol()
      },
      database: %{
        host: instance_host(resource),
        port: @instance_port,
        name: @database,
        user: session.role,
        schema:
          Resources.used_schema(
            session.environment_id,
            session.application_id,
            "postgres",
            session.resource_id
          )
      }
    }
  end

  # D-179: the gateway answers at `data.<host>`, the console's host.
  defp gateway_base do
    %URI{host: host} = URI.parse(Ehos.Console.url())
    "wss://data.#{host}"
  end

  @typedoc "A CA a client keeps: its certificate in PEM, and the SHA-256 of its key in base64."
  @type kept_ca :: %{certificate: String.t(), key_sha256: String.t()}

  @doc """
  The data CA's certificate in PEM, and the SHA-256 of its public key in base64, which a client
  keeps from its first login and compares each session's with (D-149, D-179). `{:error, :missing}`
  when the installation gives none, or gives what is not a certificate.
  """
  @spec data_ca() :: {:ok, kept_ca()} | {:error, :missing}
  def data_ca, do: kept(Settings.current().data_ca())

  @doc """
  The gateway CA's certificate and its key's SHA-256, which a client keeps as it keeps the data CA,
  and verifies the data gateway against (D-181). `{:error, :missing}` as for `data_ca/0`.
  """
  @spec gateway_ca() :: {:ok, kept_ca()} | {:error, :missing}
  def gateway_ca, do: kept(Settings.current().gateway_ca())

  defp kept({:ok, pem}) do
    case :public_key.pem_decode(pem) do
      [{:Certificate, der, :not_encrypted} | _rest] ->
        {:ok, %{certificate: pem, key_sha256: Base.encode64(:crypto.hash(:sha256, spki(der)))}}

      _other ->
        {:error, :missing}
    end
  end

  defp kept({:error, :missing}), do: {:error, :missing}

  # The certificate's SubjectPublicKeyInfo, re-encoded as it was signed: field 7 of the plain
  # TBSCertificate record of public_key.hrl.
  defp spki(certificate_der) do
    {:Certificate, tbs, _algorithm, _signature} =
      :public_key.pkix_decode_cert(certificate_der, :plain)

    :public_key.der_encode(:SubjectPublicKeyInfo, elem(tbs, 7))
  end

  ## The data gateway

  @typedoc """
  What a data gateway's replica asks when a client opens a tunnel (D-149): the session's
  identifier, the SHA-256 of the client's key in base64, the replica's name and the tunnel's own
  identifier, which the replica made.
  """
  @type tunnel_request :: %{optional(String.t()) => term()}

  @typedoc "Where a tunnel goes, and until when: the instance's read-write service, from the session."
  @type target :: %{host: String.t(), port: pos_integer(), expires_at: DateTime.t()}

  @typedoc "Why a tunnel was refused."
  @type tunnel_refusal :: :refused | :too_many | {:ended, Session.end_reason()}

  @typedoc """
  What a replica reports at its check: its name, `asOf`, when it took the report by its own clock
  (ISO 8601), the tunnels it has open, and those it closed since its last check that were not
  acknowledged yet, each with its session.
  """
  @type tunnel_report :: %{optional(String.t()) => term()}

  @typedoc "What a check answers: the sessions whose tunnels close, and the closes taken in."
  @type check_answer :: %{
          close: [%{session: Ecto.UUID.t(), end_reason: Session.end_reason()}],
          acknowledged: [Ecto.UUID.t()]
        }

  @doc """
  The most tunnels a session has open through every gateway at once: its role's connection limit
  (D-116).
  """
  @spec tunnels_per_session() :: pos_integer()
  def tunnels_per_session, do: @connections_per_session

  @doc """
  Resolves a tunnel a client opens at a data gateway (D-149): the session's instance and its end,
  when the key is the session's, the session is open and its person still may, and the session
  has fewer than three tunnels open. A slot is reserved for the tunnel under the session's lock.

  Anything that is not the session's key, or no such session, is `:refused` with nothing reserved,
  so an identifier alone tells nothing. A person who no longer holds the capability, or is
  disabled, has the session ended as `revoked`, recorded so. Any other refusal of a session that
  exists is recorded as `data.session.tunnel`, up to 60 a minute of each kind for each session on
  each node (D-195). `opts` takes `repo:`, the pool the
  gateway's calls run on (`Ehos.DataAccess.GatewayPool`), the default pool unless given; and
  `ending:`, a `Task.Supervisor` that ends revoked sessions after the answer, so the gateway does
  not wait for the cluster, or none to end them before it.
  """
  @spec resolve_tunnel(tunnel_request(), keyword()) ::
          {:ok, target()} | {:error, tunnel_refusal()}
  def resolve_tunnel(request, opts \\ []) when is_map(request) do
    on_pool(opts, fn -> request |> resolved() |> tunnel_recorded(request["replica"]) end)
    |> revoked_now(opts)
  end

  defp resolved(%{"session" => id, "key" => key, "replica" => replica, "tunnel" => tunnel})
       when is_binary(key) and is_binary(replica) and byte_size(replica) in 1..253//1 do
    with {:ok, id} <- uuid(id),
         {:ok, tunnel} <- uuid(tunnel),
         {:ok, fingerprint} <- Base.decode64(key) do
      Repo.transact(fn -> reserved(id, fingerprint, replica, tunnel) end)
    else
      _malformed -> {:error, :refused}
    end
  end

  defp resolved(_request), do: {:error, :refused}

  defp reserved(id, fingerprint, replica, tunnel) do
    session = Repo.one(from s in Session, where: s.id == ^id, lock: "FOR UPDATE")

    with :ok <- key_of(session, fingerprint),
         :ok <- open_now(session),
         :ok <- still_holds(session),
         :ok <- slot_free(session) do
      now = DateTime.utc_now()

      _inserted =
        Repo.insert!(
          %Tunnel{id: tunnel, session_id: session.id, replica: replica, reported_at: now},
          on_conflict: :nothing
        )

      {:ok, target(session)}
    else
      {:error, refusal} -> {:error, {refusal, session}}
    end
  end

  # D-195: after the transaction rolls back, still on the gateway's pool. A session that is not
  # names nobody, as a credential that names nobody (D-46); a revoked one is recorded as its end.
  defp tunnel_recorded({:ok, target}, _replica), do: {:ok, target}
  defp tunnel_recorded({:error, :refused}, _replica), do: {:error, :refused}
  defp tunnel_recorded({:error, {:refused, nil}}, _replica), do: {:error, :refused}

  defp tunnel_recorded({:error, {{:revoke, _session} = revoke, _}}, _replica),
    do: {:error, revoke}

  defp tunnel_recorded({:error, {refusal, %Session{} = session}}, replica) do
    {kind, reason, answer} = tunnel_refusal(refusal)

    _recorded =
      Audit.recordable_refusal_against?(
        tunnel_counted(kind, session, replica),
        "data.session.tunnel",
        kind
      ) and
        Audit.refused(tunnel_actor(kind, session), "data.session.tunnel", reason,
          scope: {:application, session.application_id, session.environment_id},
          subject_id: session.person_id,
          details: tunnel_details(session, refusal, replica)
        )

    {:error, answer}
  end

  # What a refusal is counted as, recorded as, and answered.
  defp tunnel_refusal(:not_the_key), do: {:capability, :not_the_key, :refused}
  defp tunnel_refusal(:not_applied), do: {:decision, :not_applied, :refused}
  defp tunnel_refusal(:too_many), do: {:decision, :too_many, :too_many}
  defp tunnel_refusal({:ended, _reason} = ended), do: {:decision, :ended, ended}

  # D-195: a client without the key is bounded at each replica as well, so knowing more session ids
  # adds no rows.
  defp tunnel_counted(:capability, session, replica),
    do: ["session:#{session.id}", "replica:#{replica}"]

  defp tunnel_counted(:decision, session, _replica), do: ["session:#{session.id}"]

  # The session's key proves its person's client; any other key proves no one.
  defp tunnel_actor(:capability, _session), do: %Scope{via: :api}

  defp tunnel_actor(:decision, session),
    do: session.person_id |> Ehos.Accounts.get_person() |> tunnel_person()

  defp tunnel_person(%Person{} = person), do: Scope.api(person)
  defp tunnel_person(nil), do: %Scope{via: :api}

  defp tunnel_details(session, refusal, replica) do
    %{"session" => session.id, "replica" => Audit.given(replica)}
    |> maybe_put("end_reason", ended_reason(refusal))
  end

  defp ended_reason({:ended, reason}), do: Atom.to_string(reason)
  defp ended_reason(_refusal), do: nil

  # D-149: the key first, so a client without it learns nothing of the session, and takes no slot.
  defp key_of(%Session{public_key: public_key}, fingerprint) do
    with {:ok, der} <- Base.decode64(public_key),
         true <- Plug.Crypto.secure_compare(:crypto.hash(:sha256, der), fingerprint) do
      :ok
    else
      _other -> {:error, :not_the_key}
    end
  end

  defp key_of(nil, _fingerprint), do: {:error, :refused}

  defp open_now(%Session{ended_at: %DateTime{}, end_reason: reason}),
    do: {:error, {:ended, reason}}

  defp open_now(%Session{applied_at: nil}), do: {:error, :not_applied}

  defp open_now(%Session{expires_at: expires_at}) do
    if DateTime.compare(expires_at, DateTime.utc_now()) == :gt,
      do: :ok,
      else: {:error, {:ended, :expired}}
  end

  # D-116's check: the person still holds the capability of the session's level there, the
  # production rule of D-149 included, and is not disabled, which holds nothing.
  defp still_holds(%Session{} = session) do
    if holds_now?(session), do: :ok, else: {:error, {:revoke, session}}
  end

  defp holds_now?(%Session{} = session), do: held_now(session) != :none

  # What `held_through/4` answers for the session's person, level and place now: `:none` when the
  # person or the environment is gone.
  defp held_now(%Session{} = session) do
    with %Person{} = person <- Ehos.Accounts.get_person(session.person_id),
         %Environment{} = env <- Environments.get_environment(session.environment_id) do
      capability = if session.level == :write, do: @write, else: @read
      held_through(person, capability, env, {:application, session.application_id, env.id})
    else
      _gone -> :none
    end
  end

  # D-149: a replica's slots not reported for thirty seconds lapse, so a replica that died holds
  # none; they are removed as they are counted.
  defp slot_free(%Session{id: id}) do
    lapsed = DateTime.add(DateTime.utc_now(), -@tunnel_lapse_seconds, :second)

    _removed =
      Repo.delete_all(from t in Tunnel, where: t.session_id == ^id and t.reported_at <= ^lapsed)

    if Repo.aggregate(from(t in Tunnel, where: t.session_id == ^id), :count) <
         @connections_per_session,
       do: :ok,
       else: {:error, :too_many}
  end

  defp target(%Session{} = session) do
    resource = Repo.get!(Resource, session.resource_id)

    %{
      host: instance_host(resource),
      port: @instance_port,
      expires_at: session.expires_at
    }
  end

  @doc """
  The host name of `resource`'s read-write service, which its server certificate carries and a
  data gateway connects to (D-179).
  """
  @spec instance_host(Resource.t()) :: String.t()
  def instance_host(%Resource{name: name}),
    do: "#{name}-rw.#{Settings.current().data_namespace()}.svc"

  @doc "The port a session's instance listens on."
  @spec instance_port() :: pos_integer()
  def instance_port, do: @instance_port

  # Outside the transaction that found it, since an end writes the session's object.
  defp revoked_now({:error, {:revoke, session}}, opts) do
    revoke([session], opts)
    {:error, {:ended, :revoked}}
  end

  # Each answer by its shape: on_pool/2's success type joins its functions', check_tunnels/2's too.
  defp revoked_now({:ok, target}, _opts), do: {:ok, target}
  defp revoked_now({:error, refusal}, _opts), do: {:error, refusal}

  # With every place taken, the rows end here, before the answer: once its tunnels close, nothing
  # may report the session again, so an end left for later could be lost. Their objects are left
  # to the watch's next pass (`reconcile/2`), so the answer waits for no call to the cluster.
  defp started({:ok, _pid}, _sessions), do: :ok

  defp started({:error, :max_children}, sessions) do
    Enum.each(sessions, &finish_row(&1, :revoked, Scope.governance(), %{}))
  end

  # On the default pool: what ends a session also writes its object, which the gateway's call
  # need not wait for.
  defp revoke(sessions, opts) do
    end_all = fn -> Enum.each(sessions, &finish(&1, :revoked, Scope.governance(), %{})) end

    case Keyword.get(opts, :ending) do
      nil -> end_all.()
      supervisor -> started(Task.Supervisor.start_child(supervisor, end_all), sessions)
    end

    :ok
  end

  @doc """
  Takes a data gateway's replica's check, every fifteen seconds (D-149): what it reports open
  replaces what it reported before, what it reports closed releases its slot and is acknowledged,
  and a slot it has not reported yet stays until it lapses after thirty seconds. Each session with a tunnel open is checked as `resolve_tunnel/2` checks it, and
  the answer names those whose tunnels close, with why: a session ended or expired, or whose person
  no longer may, which ends it as `revoked`. `opts` as for `resolve_tunnel/2`, and `received:`,
  when the listener took the request, which the replicas of the governance plane read from clocks
  that agree to well under a check's interval.
  """
  @spec check_tunnels(tunnel_report(), keyword()) :: {:ok, check_answer()} | {:error, :invalid}
  def check_tunnels(report, opts) when is_map(report) do
    # When the listener took the request, by the governance plane's clock: a report received
    # before another but applied after it releases nothing that one reported.
    received = Keyword.fetch!(opts, :received)

    with {:ok, close, revoked, acknowledged} <- on_pool(opts, fn -> checked(report, received) end) do
      revoke(revoked, opts)
      {:ok, %{close: close, acknowledged: acknowledged}}
    end
  end

  defp checked(
         %{"replica" => replica, "open" => open, "closed" => closed, "asOf" => as_of},
         received
       )
       when is_binary(replica) and is_list(open) and is_list(closed) and is_binary(as_of) do
    with {:ok, as_of, _offset} <- DateTime.from_iso8601(as_of),
         {:ok, open} <- tunnels(open),
         {:ok, closed} <- tunnels(closed) do
      # A close wins over an open in the same report.
      closing_ids = MapSet.new(closed, & &1.tunnel)
      open = Enum.reject(open, &MapSet.member?(closing_ids, &1.tunnel))

      {:ok, sessions} =
        Repo.transact(fn -> {:ok, reported(replica, open, closed, as_of, received)} end)

      {close, revoked} = closing(Enum.uniq(Enum.map(open, & &1.session)), sessions)
      {:ok, close, revoked, Enum.map(closed, & &1.tunnel)}
    else
      _invalid -> {:error, :invalid}
    end
  end

  defp checked(_report, _received), do: {:error, :invalid}

  defp tunnels(list) do
    Enum.reduce_while(list, {:ok, []}, fn
      %{"tunnel" => tunnel, "session" => session}, {:ok, acc} ->
        with {:ok, tunnel} <- uuid(tunnel),
             {:ok, session} <- uuid(session) do
          {:cont, {:ok, [%{tunnel: tunnel, session: session} | acc]}}
        else
          _malformed -> {:halt, {:error, :invalid}}
        end

      _other, _acc ->
        {:halt, {:error, :invalid}}
    end)
  end

  # The reported sessions are locked first, in one order, as a resolve locks its session before
  # its slots, then the replica's row, so a check and a resolve never wait for each other the
  # other way round, and a replica's checks apply one at a time.
  #
  # What a replica reports replaces what it reported before: a slot that a report it took earlier
  # named, and this one leaves out, has closed. A slot no report has named yet stays until it
  # lapses, since a tunnel resolved before a report may register after it. Which report is earlier
  # is told by the replica's own clock alone, never against another's: a report it took before
  # one already applied is stale, releases nothing it leaves out and brings back no slot. What a
  # replica reports closed is released in any case, and its report releases its own slots alone.
  # A slot lapses by the governance plane's clock alone.
  defp reported(replica, open, closed, as_of, received) do
    lapsed = DateTime.add(DateTime.utc_now(), -@tunnel_lapse_seconds, :second)
    closed_ids = Enum.map(closed, & &1.tunnel)
    open_ids = Enum.map(open, & &1.tunnel)

    sessions =
      Repo.all(
        from s in Session,
          where: s.id in ^Enum.map(open, & &1.session),
          order_by: s.id,
          lock: "FOR UPDATE"
      )

    known = MapSet.new(sessions, & &1.id)
    locked = MapSet.to_list(known)
    stale = stale?(replica, as_of, received)

    # One statement, and lapsed slots of the locked sessions alone: a resolve removes the others'
    # under their own session's lock, so no two transactions wait on each other's rows.
    _removed =
      Repo.delete_all(
        from t in Tunnel,
          where:
            (t.replica == ^replica and
               (t.id in ^closed_ids or
                  (not (^stale) and t.id not in ^open_ids and t.as_of < ^as_of))) or
              (t.session_id in ^locked and t.reported_at <= ^lapsed)
      )

    ids =
      for %{tunnel: tunnel, session: session} <- open, MapSet.member?(known, session), do: tunnel

    if stale,
      do: touched(replica, ids, received),
      else: named(replica, open, ids, as_of, received)

    sessions
  end

  # A stale report keeps the slots that still exist from lapsing, and brings back none: a tunnel
  # it names may have closed since, and its close been taken.
  defp touched(replica, ids, received) do
    Repo.update_all(
      from(t in Tunnel,
        where: t.replica == ^replica and t.id in ^ids,
        update: [set: [reported_at: fragment("GREATEST(?, ?)", t.reported_at, ^received)]]
      ),
      []
    )
  end

  # Upserted in bulk, as the replica's report decides every row it names: a slot lapsed while its
  # replica was cut off counts again once named.
  defp named(replica, open, ids, as_of, received) do
    rows =
      for %{tunnel: tunnel, session: session} <- open, tunnel in ids do
        %{
          id: tunnel,
          session_id: session,
          replica: replica,
          reported_at: received,
          as_of: as_of,
          inserted_at: received
        }
      end

    Repo.insert_all(Tunnel, rows,
      on_conflict:
        from(t in Tunnel,
          update: [
            set: [
              reported_at: fragment("GREATEST(?, EXCLUDED.reported_at)", t.reported_at),
              as_of: fragment("GREATEST(?, EXCLUDED.as_of)", t.as_of),
              replica: fragment("EXCLUDED.replica")
            ]
          ]
        ),
      conflict_target: :id
    )
  end

  # Whether the replica took a newer report already applied, by its own clock. Its row is made
  # first, so there is always one to lock, a first report's too. It keeps the newest applied
  # report's time, and when it arrived. A row not refreshed for an hour is removed: a pod long
  # gone, or one whose every report has been stale that long, as after its clock ran ahead,
  # which so starts its order again. Rows another check holds are left for a later one.
  defp stale?(replica, as_of, received) do
    taken = DateTime.to_naive(as_of)
    arrived = DateTime.to_naive(received)

    {made, _} =
      Repo.insert_all(
        "data_gateway_replicas",
        [%{replica: replica, as_of: taken, reported_at: arrived}],
        on_conflict: :nothing
      )

    newest =
      Repo.one(
        from r in "data_gateway_replicas",
          where: r.replica == ^replica,
          select: type(r.as_of, :utc_datetime_usec),
          lock: "FOR UPDATE"
      )

    stale = made == 0 and newest != nil and DateTime.compare(newest, as_of) == :gt

    _kept =
      if not stale,
        do:
          Repo.update_all(from(r in "data_gateway_replicas", where: r.replica == ^replica),
            set: [as_of: taken, reported_at: arrived]
          )

    gone = NaiveDateTime.add(arrived, -3_600, :second)

    old =
      from r in "data_gateway_replicas",
        where: r.reported_at < ^gone and r.replica != ^replica,
        select: r.replica,
        lock: "FOR UPDATE SKIP LOCKED"

    _removed =
      Repo.delete_all(from r in "data_gateway_replicas", where: r.replica in subquery(old))

    stale
  end

  # D-116's check for each reported session, the person's right asked once for each person,
  # level and place, as many sessions share them.
  defp closing(ids, sessions) do
    by_id = Map.new(sessions, &{&1.id, &1})
    now = DateTime.utc_now()

    {close, revoked, _held} =
      Enum.reduce(ids, {[], [], %{}}, fn id, {close, revoked, held} ->
        case Map.fetch(by_id, id) do
          :error -> {[%{session: id, end_reason: :gone} | close], revoked, held}
          {:ok, session} -> may_stay(session, now, close, revoked, held)
        end
      end)

    {Enum.reverse(close), revoked}
  end

  defp may_stay(%Session{ended_at: %DateTime{}} = s, _now, close, revoked, held),
    do: {[%{session: s.id, end_reason: s.end_reason} | close], revoked, held}

  defp may_stay(%Session{} = s, now, close, revoked, held) do
    if DateTime.compare(s.expires_at, now) == :gt,
      do: holding(s, close, revoked, held),
      else: {[%{session: s.id, end_reason: :expired} | close], revoked, held}
  end

  defp holding(%Session{} = s, close, revoked, held) do
    key = {s.person_id, s.application_id, s.environment_id, s.level}
    holds = Map.get_lazy(held, key, fn -> holds_now?(s) end)
    held = Map.put(held, key, holds)

    if holds,
      do: {close, revoked, held},
      else: {[%{session: s.id, end_reason: :revoked} | close], [s | revoked], held}
  end

  defp uuid(value) when is_binary(value) and byte_size(value) == 36, do: Ecto.UUID.cast(value)
  defp uuid(_value), do: :error

  # D-149: the gateway's calls run on a pool of their own, so they never take the console's.
  defp on_pool(opts, fun) do
    case Keyword.get(opts, :repo) do
      nil ->
        fun.()

      pool ->
        previous = Repo.put_dynamic_repo(pool)

        try do
          fun.()
        after
          Repo.put_dynamic_repo(previous)
        end
    end
  end

  ## What the cluster says

  @doc """
  Takes in what the operator reports in an `EhosSession`'s status: its role applied, its end
  applied, or its role dropped, whose object the governance plane then deletes. Called by
  `Ehos.DataAccess.Watch` for each change it sees; doing it twice changes nothing.
  """
  @spec observed(map()) :: :ok
  def observed(%{"metadata" => %{"name" => name}, "spec" => %{"role" => role}} = object)
      when is_binary(name) and is_binary(role) do
    case Repo.get_by(Session, role: role) do
      nil -> :ok
      session -> observed(session, object, conditions(object))
    end
  end

  def observed(_object), do: :ok

  defp observed(session, object, conditions) do
    session =
      if conditions["RoleApplied"]["status"] == "True" and is_nil(session.applied_at),
        do: applied(session),
        else: session

    _ended = observed_end(session, conditions["Ended"])
    _moved = moved_again(session, object)

    if conditions["RoleDropped"]["status"] == "True", do: deleted(session), else: :ok
  end

  defp observed_end(%Session{ended_at: nil} = session, %{"reason" => reason}) do
    finish(session, operator_end(reason, session), Scope.governance(), %{
      "operator_reason" => reason
    })
  end

  defp observed_end(_session, _ended), do: :ok

  # At its time it expired; before its role was applied the operator refused it; after, its role
  # was taken from it, as when its Secret was replaced or its role deleted.
  defp operator_end("Expired", _session), do: :expired
  defp operator_end("DeploymentRollingOut", _session), do: :deployment
  defp operator_end(_reason, %Session{applied_at: nil}), do: :refused
  defp operator_end(_reason, %Session{}), do: :gone

  # An ended row whose object still ends later: the move failed, and is made again.
  defp moved_again(%Session{ended_at: %DateTime{}} = session, %{"spec" => %{"end" => ends}}) do
    with {:ok, at, _offset} <- DateTime.from_iso8601(ends),
         true <- DateTime.diff(at, session.ended_at) > 1,
         true <- DateTime.compare(at, DateTime.utc_now()) == :gt do
      end_object(session)
    end
  end

  # D-203: an open row its role binding's end moved earlier, whose object still ends later.
  defp moved_again(
         %Session{ended_at: nil, ends_with_role_binding: true} = session,
         %{"spec" => %{"end" => ends}}
       ) do
    with {:ok, at, _offset} <- DateTime.from_iso8601(ends),
         true <- DateTime.diff(at, session.expires_at) > 1 do
      moved_object(session, session.expires_at)
    end
  end

  defp moved_again(_session, _object), do: :ok

  defp deleted(session) do
    case Cluster.current().delete_session(Session.object_name(session)) do
      :ok ->
        :ok

      {:error, reason} ->
        Logger.warning(
          "Deleting the session #{session.role}'s object failed: #{Ehos.Cluster.describe(reason)}"
        )
    end
  end

  @doc """
  Takes in that the `EhosSession` named for `role` is gone: from then its session no longer
  counts in its instance's share (D-149). A session not ended by then is ended, recorded so.
  """
  @spec gone(String.t()) :: :ok
  def gone(role) when is_binary(role) do
    case Repo.get_by(Session, role: role) do
      nil -> :ok
      session -> gone_session(session)
    end
  end

  defp gone_session(%Session{gone_at: %DateTime{}}), do: :ok

  defp gone_session(session) do
    _ended =
      if is_nil(session.ended_at), do: finish(session, :gone, Scope.governance(), %{})

    now = DateTime.utc_now()

    _updated =
      Repo.update_all(from(s in Session, where: s.id == ^session.id and is_nil(s.gone_at)),
        set: [gone_at: now, updated_at: now]
      )

    :ok
  end

  @doc """
  Ends, as `revoked`, every open session whose person no longer may open it, as the data gateway's
  check asks it (#1686): a role binding removed, a grant revoked, an entry of an environment
  template removed or the person disabled; and every open session on an instance the chart no
  longer lists, whose `pg_hba` it no longer writes (#1817), recorded with the instance's name and
  `"listed" => false`; the keeper ends a connection open there while the chart finds the
  instance kept (#1604). Each is recorded as `data.session.end` and its
  object's end moves to now, so the operator ends its role, whether or not a tunnel is open. Each
  of the watch's passes calls it, so a session ends about one pass after the right that admitted
  it, not when it expires; its role then ends as any ended session's does.

  In production, a session held through a role binding whose end, less the clock margin, is
  earlier than its own has its row's end and its object's moved to it, still open (D-203). The
  role binding is read with the query that decides whether the person holds it, once per group of
  sessions of one person, place and level.
  """
  @spec revoke_unheld(DateTime.t()) :: :ok
  def revoke_unheld(now \\ DateTime.utc_now()) do
    sessions = Repo.all(from s in Session, where: is_nil(s.ended_at) and s.expires_at > ^now)
    # Read after the sessions: each was open when its instance was seen not listed, so one opened
    # on an instance listed again in between is not ended on what an earlier read saw.
    unlisted = Map.new(Resources.unlisted_instances(), &{&1.id, &1.name})
    {on_unlisted, open} = Enum.split_with(sessions, &Map.has_key?(unlisted, &1.resource_id))

    Enum.each(on_unlisted, fn session ->
      details = %{"resource" => unlisted[session.resource_id], "listed" => false}
      finish(session, :revoked, Scope.governance(), details)
    end)

    open
    |> Enum.group_by(&{&1.person_id, &1.application_id, &1.environment_id, &1.level})
    |> Enum.each(fn {_key, [session | _same] = sessions} -> kept(held_now(session), sessions) end)
  end

  # D-203: a group no role binding holds ends; one held through a role binding that ends has each
  # session that would outlive it moved to that end, less the margin, still open.
  defp kept(:none, sessions),
    do: Enum.each(sessions, &finish(&1, :revoked, Scope.governance(), %{}))

  defp kept({:held, nil}, _sessions), do: :ok

  defp kept({:held, %RoleBinding{expires_at: binding_end}}, sessions) do
    bound = within_binding(binding_end)

    sessions
    |> Enum.filter(&(DateTime.compare(&1.expires_at, bound) == :gt))
    |> Enum.each(&shortened(&1, bound))
  end

  # The row's end first, then its object's, as `finish/4` moves an end; the row only while it is
  # open and ends later, so a pass that read it before it ended or was moved changes nothing.
  defp shortened(%Session{id: id} = session, bound) do
    {count, _rows} =
      Repo.update_all(
        from(s in Session,
          where: s.id == ^id and is_nil(s.ended_at) and s.expires_at > ^bound
        ),
        set: [expires_at: bound, ends_with_role_binding: true, updated_at: DateTime.utc_now()]
      )

    if count == 1, do: moved_object(session, bound), else: :ok
  end

  defp moved_object(%Session{} = session, at) do
    case Cluster.current().end_session(Session.object_name(session), at) do
      :ok ->
        :ok

      {:error, reason} ->
        # The watch's next pass moves the object's end again (`moved_again/2`).
        Logger.warning(
          "Moving the end of the session #{session.role}'s object failed: " <>
            Ehos.Cluster.describe(reason)
        )
    end
  end

  @doc """
  Compares every `EhosSession` with the sessions EHOS keeps, as `objects` lists them: each object
  is `observed/1`; a session whose object is gone is `gone/1`; an object no session names is
  deleted, so the operator ends its role. A row or an object younger than a minute, at
  `listed_at`, when the list was taken, is left for the next pass, since a row commits before its
  object is written, and an object may outlive a create that timed out. Each of the watch's
  passes calls it.
  """
  @spec reconcile([map()], DateTime.t()) :: :ok
  def reconcile(objects, listed_at \\ DateTime.utc_now()) when is_list(objects) do
    # From when the list was taken: a session opened after it is never missing from it.
    settled = DateTime.add(listed_at, -@settle_seconds, :second)

    roles =
      for %{"spec" => %{"role" => role}} <- objects, is_binary(role), into: MapSet.new(), do: role

    known = known_roles(roles)

    Enum.each(objects, fn object ->
      role = get_in(object, ["spec", "role"])

      if MapSet.member?(known, role),
        do: observed(object),
        else: unknown_object(object, settled)
    end)

    Repo.all(
      from s in Session,
        where: is_nil(s.gone_at) and s.opened_at < ^settled,
        select: s.role
    )
    |> Enum.reject(&MapSet.member?(roles, &1))
    |> Enum.each(&gone/1)
  end

  defp known_roles(roles) do
    list = MapSet.to_list(roles)
    Repo.all(from(s in Session, where: s.role in ^list, select: s.role)) |> MapSet.new()
  end

  defp unknown_object(%{"metadata" => %{"name" => name} = metadata}, settled) do
    with {:ok, created, _offset} <- DateTime.from_iso8601(metadata["creationTimestamp"] || ""),
         :lt <- DateTime.compare(created, settled),
         false <- Map.has_key?(metadata, "deletionTimestamp") do
      Logger.info("Deleting the session object #{name}, which no session of EHOS names")
      _deleted = Cluster.current().delete_session(name)
    end

    :ok
  end

  defp unknown_object(_object, _settled), do: :ok

  defp conditions(object) do
    for %{"type" => type} = condition <- get_in(object, ["status", "conditions"]) || [],
        into: %{},
        do: {type, condition}
  end

  ## Shared

  defp given(application, environment, request) do
    %{
      "application" => Audit.given(application),
      "environment" => Audit.given(environment)
    }
    |> maybe_put("level", request["level"] && Audit.given(request["level"]))
  end

  defp maybe_put(map, _key, nil), do: map
  defp maybe_put(map, key, value), do: Map.put(map, key, value)

  defp principal(%Scope{} = scope), do: Scope.principal(scope)
  defp principal(nil), do: nil

  # D-145: a caller looping on what it may not do is refused all the same, unrecorded past its
  # bound.
  defp refused(scope, action, entry) do
    _recorded =
      Audit.recordable_refusal?(scope, action, :capability) and
        Audit.refused(scope, action, :missing_capability, entry)

    {:error, :forbidden}
  end

  defp told_forbidden({:error, :missing_capability}), do: {:error, :forbidden}
  defp told_forbidden(result), do: result
end
