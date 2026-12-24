defmodule Ehos.Operator.DeploymentController.Bus do
  @moduledoc """
  Applies and removes a deployment's bus proxy in `ehos-bus` (D-206): the proxy for what the
  deployment publishes and subscribes to, its NATS user, the rule admitting the workload's pods to
  it, and the installation's pull credential's copy there.

  While pods of two versions may run, the proxy holds both versions' publications and consumers, and
  what it held: it is narrowed to the applied one's once its `Deployment` is complete with no other
  pod left. A user replaced while still valid is named on the proxy's Secret, and revoked in the
  environment's account (`Ehos.Operator.Nats.Accounts.revoke/4`) once the proxy's pod that holds
  its successor is available and no other pod of it is left: so the proxy serves throughout, and once it has
  rolled out, one user of it works. A proxy that goes has its user and those it names revoked
  first. Where the account revokes as many users as it keeps, a replaced user stays named until it
  expires, and a proxy that goes leaves its users to expire, logged.

  What the proxy is to hold is read, and the versions whose pods may run together checked against
  what NATS takes, before the deployment's data or sessions are touched (`planned/6`); it is
  applied after them (`bus_proxy/2`). While a version is refused for holding too much, the proxy of
  the one in force is applied again from what that version holds, so its user is renewed and the
  users it replaced are revoked; where that version uses no events and runs alone, the proxy goes.

  Where the installation runs no events, nothing is read or written in `ehos-bus`, which then has no
  Role of the operator's: a deployment that publishes or subscribes is applied without a proxy, and
  says why.
  """

  import Ehos.Operator.DeploymentController.Objects,
    only: [applied: 3, deleted: 6, listed: 6, each: 2, describe: 1, deployment: 2]

  require Logger

  alias Ehos.Operator.{BusProxy, Environment, Kube, Rollout, Settings, Workload}
  alias Ehos.Operator.DeploymentController.{Egress, Objects, Target}
  alias Ehos.Operator.Nats
  alias Ehos.Operator.Nats.{Accounts, Keys, Nkey, Users}

  @reason "BusProxyNotApplied"
  # #2001: more names than its NATS user can carry to the server.
  @too_many "EventsTooMany"
  @terminal ["Succeeded", "Failed"]
  # How far ahead of this node's clock a replaced user's issue may be: another replica's clock.
  @skew 24 * 3600

  @typedoc """
  What `planned/6` read for `bus_proxy/2` to apply: the workload, and what its proxy is to hold
  with the user it holds now, the installation's settings and NATS's, and the environment's object.
  """
  @opaque plan ::
            {:without_events, Workload.t(), BusProxy.held()}
            | {:nothing, Workload.t()}
            | {:gone, Workload.t(), events()}
            | {:proxy, Workload.t(), {BusProxy.held(), current()}, events(), map()}

  # `current` holds the proxy's user, its seed included, as the private steps before #2009 did: a
  # clause of `bus_proxy/2` takes each shape of the plan, so no error prints it.
  @typep events :: {Environment.t(), Ehos.Operator.Nats.Settings.t()}
  @typep current :: :none | map()

  @doc """
  What `bus_proxy/2` is to apply for `workload`, applied from `source`, for `resource`, its
  `EhosDeployment`, in the environment `environment`, its `EhosEnvironment` or nil: read before
  the deployment's data or sessions are touched. `{:error, "EventsTooMany", message}` where the
  versions whose pods may run hold together more than a proxy may (#2001): the proxy of the
  version in force is kept, or removed, as `version_fits/5` says.
  """
  @spec planned(
          K8s.Conn.t(),
          map(),
          Workload.t(),
          Environment.t(),
          Rollout.source(),
          map() | nil
        ) :: {:ok, plan()} | Objects.error()
  def planned(conn, resource, workload, settings, source, environment) do
    with {:ok, held} <- held(resource, specs(resource, source)) do
      planned_where(conn, {resource, workload, source}, held, events(settings), environment)
    end
  end

  @doc """
  Applies the bus proxy `plan` says, or removes it when it holds nothing: `{:ok, :ok}`, or
  `{:ok, refusal}` when the deployment publishes or subscribes in an installation that runs no
  events, which is applied without a proxy and says so in its `Ready`.
  """
  @spec bus_proxy(K8s.Conn.t(), plan()) :: {:ok, Objects.result()} | Objects.error()
  def bus_proxy(conn, {:without_events, workload, held}),
    do: with(:ok <- policy_removed(conn, workload, @reason), do: {:ok, without_events(held)})

  def bus_proxy(conn, {:nothing, workload}),
    do: with(:ok <- policy_removed(conn, workload, @reason), do: {:ok, :ok})

  def bus_proxy(conn, {:gone, workload, events}), do: gone(conn, workload, events)

  def bus_proxy(conn, {:proxy, workload, held_current, events, environment}) do
    conn
    |> applied_proxy(workload, held_current, events, environment)
    |> proxy_outcome()
  end

  @doc """
  `:ok`, or `{:error, "EventsTooMany", message}` where `resource`'s spec alone holds more than one
  version of a bus proxy may (#2001), in an installation that runs events: checked before anything
  of the deployment is done, so a refused version changes nothing of the one in force but its
  proxy, `workload`'s, in the environment `environment`: that proxy is applied again from what the
  version in force holds, so its user is renewed, or removed where that version uses no events and
  its pods alone run. A failure of that is said in the refusal. Without
  events the deployment is applied with no proxy, as `bus_proxy/2` says.
  """
  @spec version_fits(K8s.Conn.t(), map(), Workload.t(), Environment.t(), map() | nil) ::
          :ok | Objects.error()
  def version_fits(conn, %{"spec" => spec} = resource, workload, settings, environment) do
    with {_settings, _nats} = events <- events(settings),
         {:error, message} <- BusProxy.version_fits(spec["application"], spec) do
      conn
      |> current_user(workload, @reason)
      |> kept(conn, {resource, workload, :unread}, {events, environment})
      |> refused(workload, message)
    else
      _fits_or_no_events -> :ok
    end
  end

  @doc """
  Removes the bus proxy of `workload`, its names, revoking its user first, where the installation
  runs events; a failure is `reason`. The workload's rule to it is the caller's, by its name.
  """
  @spec bus_removed(K8s.Conn.t(), Workload.names(), String.t()) :: Objects.result()
  def bus_removed(conn, workload, reason) do
    case Settings.current().environment() do
      %Environment{} = settings -> removed_where(events(settings), conn, workload, reason)
      nil -> :ok
    end
  end

  defp removed_where(nil, _conn, _workload, _reason), do: :ok

  defp removed_where(_events, conn, workload, reason) do
    with {:ok, current} <- current_user(conn, workload, reason),
         do: proxy_removed(conn, workload, current, reason)
  end

  # The installation's settings and NATS's, or nil where it runs no events.
  defp events(%Environment{events: %{}} = settings) do
    case Settings.current().nats() do
      nil -> nil
      nats -> {settings, nats}
    end
  end

  defp events(_settings), do: nil

  # Every spec whose pods may run: the spec, the one applied in its place, and the last available.
  defp specs(resource, source),
    do:
      Enum.uniq(
        Enum.reject(
          [resource["spec"], applied_spec(resource, source), last_available(resource)],
          &is_nil/1
        )
      )

  defp applied_spec(_resource, {:spec, spec}), do: spec
  defp applied_spec(_resource, {:restore, spec}), do: spec
  defp applied_spec(resource, :scaled_to_zero), do: resource["spec"]

  defp last_available(resource), do: get_in(resource, ["status", "lastAvailable"])

  defp held(resource, specs) do
    case BusProxy.held(resource["spec"]["application"], specs) do
      {:ok, held} -> {:ok, held}
      {:error, message} -> {:error, @reason, message}
    end
  end

  # The workload's rule to a proxy goes either way: one an installation that ran events left.
  defp planned_where(_conn, {_resource, workload, _source}, held, nil, _environment),
    do: {:ok, {:without_events, workload, held}}

  defp planned_where(conn, {_resource, workload, _source} = applying, held, events, environment) do
    with {:ok, current} <- current_user(conn, workload, @reason) do
      planned_with(conn, applying, {held, current}, events, environment)
    end
  end

  # No proxy and nothing to hold: one read of its configuration, and one of the workload's rule.
  defp planned_with(_conn, {_resource, workload, _source}, {held, :none}, _events, _environment)
       when held == %{publishes: [], consumers: []},
       do: {:ok, {:nothing, workload}}

  # A proxy that holds what an old pod may still use stays until that pod is gone, also when the
  # applied spec uses no events.
  defp planned_with(
         conn,
         {resource, workload, _source} = applying,
         {held, current},
         events,
         environment
       ) do
    with {:ok, observation} <- observation(conn, workload),
         {:ok, held} <- narrowed(observation, applying, held, current),
         do:
           narrowed_plan(
             conn,
             {resource, workload, observation},
             {held, current},
             events,
             environment
           )
  end

  # Narrowed to a spec that uses no events, as a stalled one's put back: the proxy goes.
  defp narrowed_plan(
         conn,
         {_resource, workload, _observation} = judged,
         {held, _current} = held_current,
         events,
         environment
       ) do
    cond do
      not BusProxy.any?(held) ->
        {:ok, {:gone, workload, events}}

      environment == nil ->
        {:error, @reason, "The environment's EhosEnvironment is not found."}

      true ->
        fitting(conn, judged, held_current, {events, environment})
    end
  end

  # What the proxy holds while a rollout runs, the union of the versions whose pods may run.
  defp fitting(
         conn,
         {_resource, workload, _observation} = judged,
         {held, current},
         {events, environment}
       ) do
    case BusProxy.fits(held) do
      :ok ->
        {:ok, {:proxy, workload, {held, current}, events, environment}}

      {:error, message} ->
        {:ok, current}
        |> kept(conn, judged, {events, environment})
        |> refused(workload, message)
    end
  end

  # #2009: while a version is refused, the proxy of the one in force is applied again, so its user
  # is issued again before it expires and the users it replaced are revoked. It holds what the
  # version in force holds once only its pods run, so a refusal does not keep the names of a
  # version whose pods are gone; where that version uses no events, the proxy goes. A proxy with
  # no configuration, or one that cannot be read, has nothing to keep: applying it would cut the
  # running workload off.
  defp kept(
         {:ok, %{claims: %{}} = current},
         conn,
         {_resource, workload, _observation} = judged,
         {events, environment}
       )
       when is_map(environment) do
    conn
    |> in_force(judged, current)
    |> kept_as(conn, workload, {current, events, environment})
  end

  defp kept({:ok, %{claims: %{}}}, _conn, _judged, {_events, nil}),
    do: {:error, @reason, "The environment's EhosEnvironment is not found."}

  defp kept({:ok, _none_or_unreadable}, _conn, _judged, _events_environment), do: :ok
  defp kept(error, _conn, _judged, _events_environment), do: error

  defp kept_as({:ok, :gone}, conn, workload, {_current, events, _environment}) do
    case gone(conn, workload, events) do
      {:ok, :ok} -> :ok
      error -> error
    end
  end

  defp kept_as({:ok, held}, conn, workload, {current, events, environment}) do
    if BusProxy.any?(held),
      do: applied_proxy(conn, workload, {held, current}, events, environment),
      else: :ok
  end

  defp kept_as(error, _conn, _workload, _current_events_environment), do: error

  # What the proxy keeps for the version in force, the last available one, or `:gone` where it needs
  # none; with no last available one, what the proxy holds.
  defp in_force(conn, {resource, _workload, _observation} = judged, current),
    do: in_force(last_available(resource), conn, judged, current)

  defp in_force(nil, _conn, _judged, current), do: {:ok, current.held}

  defp in_force(spec, conn, {resource, workload, observation}, current) do
    conn
    |> observed(workload, observation)
    |> in_force_from({resource, spec}, current)
  end

  # Only the last available spec's pods run: its names alone. Otherwise what the proxy holds, never
  # widened: a refusal keeps `lastAvailable` where it is, so it may lag a version that completed,
  # the refused one included where an operator before #2001 applied it (`:settled`).
  defp in_force_from({:ok, observation}, {resource, spec}, current) do
    case rollout_state(observation, resource, {:spec, spec}) do
      :steady -> resource |> held([spec]) |> steady()
      _settled_or_rolling -> {:ok, current.held}
    end
  end

  defp in_force_from(error, _resource_spec, _current), do: error

  # The plan read the workload's pods already; a refusal of one version alone has not.
  defp observed(_conn, _workload, %{} = observation), do: {:ok, observation}
  defp observed(conn, workload, :unread), do: observation(conn, workload)

  # A version in force that uses no events, alone with its pods, needs no proxy.
  defp steady({:ok, held}), do: if(BusProxy.any?(held), do: {:ok, held}, else: {:ok, :gone})
  defp steady(error), do: error

  # The refusal is what the developer acts on, so `Ready` says it first, and then why the proxy
  # of the version in force is not renewed, which the next pass tries again.
  defp refused(:ok, _workload, message), do: {:error, @too_many, message}

  defp refused({:full, message}, workload, refusal) do
    Logger.warning(
      "The bus proxy of #{workload.application} in #{workload.environment}, kept while a " <>
        "version is refused, holds its user, but a user it replaced still works: #{message}"
    )

    {:error, @too_many, refusal}
  end

  defp refused({:error, _reason, message}, _workload, refusal),
    do:
      {:error, @too_many,
       refusal <> " The bus proxy of the version that runs now is not renewed: " <> message}

  defp proxy_outcome(:ok), do: {:ok, :ok}

  # Applied, and the workload with it, but a user it replaced still works: said in `Ready`.
  defp proxy_outcome({:full, message}),
    do:
      {:ok,
       {:error, "UsersNotRevoked",
        "The bus proxy holds its new user, but a user it replaced is not revoked and works until " <>
          "it expires: #{message}"}}

  defp proxy_outcome(error), do: error

  defp gone(conn, workload, events) do
    with :ok <- removed_where(events, conn, workload, @reason),
         :ok <- policy_removed(conn, workload, @reason),
         do: {:ok, :ok}
  end

  defp without_events(held) do
    if BusProxy.any?(held),
      do:
        {:error, "EventsNotInstalled",
         "The deployment publishes or subscribes to events, which this installation does " <>
           "not run: it is applied with no bus proxy and no EHOS_BUS_URL."},
      else: :ok
  end

  # Once the pods that may run are the applied spec's alone, the proxy holds that spec's alone.
  # Until then it holds what it held too: a spec whose pods still run may no longer be the last
  # available one, which moves once the new pods serve, before the old ones have stopped.
  # Pods of the last available version alone, which `held` holds: what the proxy held for earlier
  # versions goes, so a union no rollout could clear does not stay (#2001). Pods of another version,
  # as when `lastAvailable` lags one that completed before a pass saw it, keep the whole union.
  defp narrowed(observation, {resource, _workload, source}, held, current) do
    case rollout_state(observation, resource, source) do
      :settled -> held(resource, [applied_spec(resource, source)])
      :steady -> {:ok, held}
      :rolling -> {:ok, BusProxy.union(held, holding(current))}
    end
  end

  defp holding(%{held: held}), do: held
  defp holding(_none_or_unreadable), do: %{publishes: [], consumers: []}

  # Whether the workload's Deployment is complete with no other pod left, a terminating one
  # included, and which spec it was made from. A pod that ended stays listed until it is
  # collected, and runs nothing. Read once a pass: the plan and a refusal's upkeep judge the same
  # pods.
  defp observation(conn, workload) do
    with {:ok, current} <- read(deployment(conn, workload)),
         {:ok, pods} <-
           read(
             Kube.current().list(
               conn,
               "v1",
               "Pod",
               Workload.namespace(workload),
               Workload.selector(workload)
             )
           ) do
      running = Enum.reject(pods, &(get_in(&1, ["status", "phase"]) in @terminal))
      rollout = Rollout.observe(current, running)

      alone? =
        rollout.complete? and length(running) == rollout.wanted and
          not Enum.any?(running, &is_map_key(&1["metadata"], "deletionTimestamp"))

      {:ok, %{alone?: alone?, made_from: rollout.made_from}}
    end
  end

  # `:settled` when the Deployment made from `source` runs alone; `:steady` when the last available
  # spec's does, or a spec put back, which runs the last available one; `:rolling` otherwise.
  defp rollout_state(%{alone?: alone?, made_from: made_from}, resource, source),
    do:
      rollout_state(
        alone?,
        made_from == Rollout.made_for(resource, source),
        last_available?(resource, made_from)
      )

  defp rollout_state(true, true, _last_available), do: :settled
  defp rollout_state(true, false, true), do: :steady
  defp rollout_state(_alone, _applied, _last_available), do: :rolling

  defp last_available?(_resource, nil), do: false

  defp last_available?(resource, made_from),
    do:
      made_from == get_in(resource, ["status", "lastAvailableFrom"]) or
        String.ends_with?(made_from, "-restored")

  defp read({:ok, found}), do: {:ok, found}
  defp read({:error, error}), do: {:error, @reason, describe(error)}

  # The keys stay in this function: nothing of them reaches a message.
  defp applied_proxy(conn, workload, {held, current}, {settings, nats}, environment) do
    %{"metadata" => %{"namespace" => namespace, "uid" => uid}} = environment
    now = DateTime.utc_now()

    with :ok <- Egress.pull_credential(conn, settings, BusProxy.namespace(), @reason),
         {:ok, keys} <- nats_read(Keys.read(conn, namespace)),
         {:ok, ca} <- nats_read(Nats.ca(conn, namespace)),
         account = Keys.account(keys, uid),
         {user, retired} = user(environment, account, current, {workload, held, now}),
         config =
           BusProxy.config(workload, held, %{
             url: "tls://#{nats.host}:#{nats.port}",
             ca: ca,
             jwt: user.jwt,
             seed: user.seed
           }),
         :ok <- objects_applied(conn, workload, {settings, config}, retired) do
      retired_revoked(conn, workload, {settings, config, retired}, {environment, now})
    end
  end

  defp objects_applied(conn, workload, {settings, config}, retired) do
    objects =
      BusProxy.objects(workload, settings, config, workload.environment_type, retired) ++
        [BusProxy.workload_policy(workload)]

    each(objects, &applied(conn, &1, @reason))
  end

  # The users the proxy held before are revoked once its pod that holds the current one is
  # available and no other pod of it is left, a terminating one included. One the account has no
  # room for stays named, and is tried again. The proxy's rollout reaches no pass of its own: the
  # deployment's next pass revokes them.
  defp retired_revoked(_conn, _workload, {_settings, _config, []}, _environment_now), do: :ok

  defp retired_revoked(conn, workload, {settings, config, retired}, {environment, now}) do
    with {:ok, proxy} <- read(proxy_deployment(conn, workload)),
         {:ok, pods} <-
           read(
             Kube.current().list(
               conn,
               "v1",
               "Pod",
               BusProxy.namespace(),
               BusProxy.selector(workload)
             )
           ) do
      if BusProxy.rolled_out?(proxy, BusProxy.digest(config)) and alone?(pods),
        do:
          revoked_each(conn, workload, {settings, config, retired}, {environment, now}, retired),
        else: :ok
    end
  end

  defp alone?(pods) do
    running = Enum.reject(pods, &(get_in(&1, ["status", "phase"]) in @terminal))

    length(running) == 1 and
      not Enum.any?(running, &is_map_key(&1["metadata"], "deletionTimestamp"))
  end

  # A user named as replaced is one of this account's (`U…`), not yet expired, and issued no later
  # than a day after now: a clock behind its issue keeps it, and `Accounts.revoke/4` revokes it at
  # its issue; one issued further ahead was never the operator's to name.
  defp live(retired, now) do
    unix = DateTime.to_unix(now)

    Enum.filter(retired, fn {user, at} ->
      String.starts_with?(user, "U") and at - unix <= @skew and unix - at < Users.lifetime()
    end)
  end

  defp revoked_each(conn, workload, {settings, config, retired}, {environment, now}, live) do
    {kept, errors} =
      Enum.reduce(live, {[], []}, fn user, {kept, errors} ->
        retired_answer(Accounts.revoke(conn, environment, user, now), user, {kept, errors})
      end)

    kept = Enum.reverse(kept)

    with :ok <- kept_named(conn, workload, {settings, config, retired}, kept),
         do: first_error(errors)
  end

  defp retired_answer(:ok, _user, acc), do: acc

  defp retired_answer({:full, message}, user, {kept, errors}),
    do: {[user | kept], [{:full, message} | errors]}

  defp retired_answer({:error, message}, user, {kept, errors}),
    do: {[user | kept], [message | errors]}

  defp kept_named(_conn, _workload, {_settings, _config, retired}, retired), do: :ok

  defp kept_named(conn, workload, {settings, config, _retired}, kept) do
    [secret | _rest] =
      BusProxy.objects(workload, settings, config, workload.environment_type, kept)

    applied(conn, secret, @reason)
  end

  # An error the next pass may correct first; a full account, which only time empties, after it.
  defp first_error([]), do: :ok

  defp first_error(errors) do
    case Enum.reject(errors, &match?({:full, _message}, &1)) do
      [] -> List.last(errors)
      messages -> {:error, @reason, List.last(messages)}
    end
  end

  defp proxy_deployment(conn, workload) do
    case Kube.current().get(
           conn,
           "apps/v1",
           "Deployment",
           BusProxy.namespace(),
           BusProxy.name(workload)
         ) do
      {:error, :not_found} -> {:ok, nil}
      answer -> answer
    end
  end

  defp nats_read({:ok, value}), do: {:ok, value}
  defp nats_read({:error, message}), do: {:error, @reason, message}

  # The user the proxy is to hold, and those it held before, still to revoke.
  defp user(environment, account, current, {workload, held, now}) do
    rights = BusProxy.rights(held)
    revoked = Accounts.revoked(environment, now)

    {claims, retired} =
      if is_map(current), do: {current.claims, live(current.retired, now)}, else: {nil, []}

    case Users.next(claims, Nkey.public_key(account), rights, {revoked, now}) do
      :keep ->
        {current.user, retired}

      :issue ->
        {Users.issue(account, user_name(workload), rights, now), retired}

      {:replace, public_key} ->
        {Users.issue(account, user_name(workload), rights, now),
         Enum.uniq(retired ++ [{public_key, claims.issued_at}])}
    end
  end

  defp user_name(%{application: application, environment: environment}),
    do: "ehos-bus-proxy:#{environment}/#{application}"

  # The user the proxy's configuration holds, with what its JWT says, and the users it names as
  # replaced; `:none` when it has no configuration. A configuration that cannot be read holds no
  # user and nothing, and the users it names are still read.
  defp current_user(conn, workload, reason) do
    case Kube.current().get(conn, "v1", "Secret", BusProxy.namespace(), BusProxy.name(workload)) do
      {:ok, secret} ->
        {:ok, held_user(secret, workload.application)}

      {:error, :not_found} ->
        {:ok, :none}

      {:error, error} ->
        {:error, reason, "Secret #{BusProxy.name(workload)}: #{describe(error)}"}
    end
  end

  defp held_user(secret, application) do
    with {:ok, json} <- BusProxy.config_of(secret),
         {:ok, %{"nats" => %{"jwt" => jwt, "seed" => seed}} = document} when is_binary(seed) <-
           Jason.decode(json),
         {:ok, claims} <- Users.claims(jwt) do
      %{
        claims: claims,
        user: %{jwt: jwt, seed: seed},
        held: BusProxy.held_of(application, document),
        retired: BusProxy.retired_of(secret)
      }
    else
      _unreadable ->
        %{
          claims: nil,
          user: nil,
          held: %{publishes: [], consumers: []},
          retired: BusProxy.retired_of(secret)
        }
    end
  end

  # The configuration is applied first and removed last, so a proxy with none has nothing left:
  # one read, on a pass that finds nothing to remove. One that cannot be read names no current user
  # to revoke, which is left to expire; the users it names as replaced are revoked.
  defp proxy_removed(_conn, _workload, :none, _reason), do: :ok

  defp proxy_removed(conn, workload, %{claims: nil, retired: retired}, reason) do
    Logger.warning(
      "The bus proxy of #{workload.application} in #{workload.environment} goes with its user " <>
        "not revoked: its configuration cannot be read"
    )

    with :ok <- revoked_with(conn, workload, live(retired, DateTime.utc_now()), reason),
         do: objects_removed(conn, workload, reason)
  end

  defp proxy_removed(conn, workload, %{claims: claims, retired: retired}, reason) do
    users = [{claims.public_key, claims.issued_at} | live(retired, DateTime.utc_now())]

    with :ok <- revoked_with(conn, workload, users, reason),
         do: objects_removed(conn, workload, reason)
  end

  defp revoked_with(conn, workload, users, reason) do
    case Target.object(conn, workload.environment) do
      # Gone, and its account with it.
      {:ok, nil} ->
        :ok

      {:ok, environment} ->
        each(users, fn user ->
          conn
          |> Accounts.revoke(environment, user, DateTime.utc_now())
          |> removal_revoked(workload, reason)
        end)

      {:error, _given, message} ->
        {:error, reason, message}
    end
  end

  # A full account does not keep a proxy that goes: its user expires within 30 days.
  defp removal_revoked(:ok, _workload, _reason), do: :ok

  defp removal_revoked({:full, message}, workload, _reason) do
    Logger.warning(
      "The bus proxy of #{workload.application} in #{workload.environment} goes with its user " <>
        "not revoked: #{message}"
    )

    :ok
  end

  defp removal_revoked({:error, message}, _workload, reason), do: {:error, reason, message}

  # The proxy first, so no pod runs on without its rule, then its rule, address and configuration.
  defp objects_removed(conn, workload, reason) do
    labels = Workload.labels(workload)

    each(BusProxy.kinds(), fn {api_version, kind} ->
      kind_removed(conn, {api_version, kind}, labels, reason)
    end)
  end

  defp kind_removed(conn, {api_version, kind}, labels, reason) do
    namespace = BusProxy.namespace()

    with {:ok, objects} <- listed(conn, api_version, kind, namespace, labels, reason) do
      each(objects, &deleted(conn, api_version, kind, namespace, &1["metadata"]["name"], reason))
    end
  end

  # Read first, so a pass that finds nothing to remove writes nothing.
  defp policy_removed(conn, workload, reason) do
    namespace = Workload.namespace(workload)
    name = BusProxy.policy_name(workload)

    case Kube.current().get(conn, "networking.k8s.io/v1", "NetworkPolicy", namespace, name) do
      {:error, :not_found} ->
        :ok

      {:ok, _rule} ->
        deleted(conn, "networking.k8s.io/v1", "NetworkPolicy", namespace, name, reason)

      {:error, error} ->
        {:error, reason, "NetworkPolicy #{name}: #{describe(error)}"}
    end
  end
end
