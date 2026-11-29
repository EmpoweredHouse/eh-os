defmodule Ehos.Operator.DeploymentController.Bus do
  @moduledoc """
  Applies and removes a deployment's bus proxy in `ehos-bus` (D-206): the proxy for what the
  deployment publishes and subscribes to, its NATS user, the rule admitting the workload's pods to
  it, and the installation's pull credential's copy there.

  While pods of two versions may run, the proxy holds both versions' publications and consumers: it
  is narrowed to the applied one's once its `Deployment` is complete with no other pod left. A user
  that is replaced while still valid, or whose proxy goes, is revoked in the environment's account
  first (`Ehos.Operator.Nats.Accounts.revoke/4`); where the account revokes as many users as it
  keeps, a replacement waits, and a proxy that goes leaves its user to expire, logged. A pass that stops after the revocation is recorded finds
  the user it holds revoked, revokes it again, which pushes the revocation to NATS, and issues
  another.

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
  @terminal ["Succeeded", "Failed"]

  @doc """
  Applies `workload`'s bus proxy for `resource`, its `EhosDeployment`, applied from `source`, in
  the environment `environment`, its `EhosEnvironment` or nil, or removes it when it holds nothing:
  `{:ok, :ok}`, or `{:ok, refusal}` when the deployment publishes or subscribes in an installation
  that runs no events, which is applied without a proxy and says so in its `Ready`.
  """
  @spec bus_proxy(
          K8s.Conn.t(),
          map(),
          Workload.t(),
          Environment.t(),
          Rollout.source(),
          map() | nil
        ) ::
          {:ok, Objects.result()} | Objects.error()
  def bus_proxy(conn, resource, workload, settings, source, environment) do
    with {:ok, held} <- held(resource, specs(resource, source)) do
      placed(conn, {resource, workload, source}, held, events(settings), environment)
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
  defp placed(conn, {_resource, workload, _source}, held, nil, _environment) do
    with :ok <- policy_removed(conn, workload, @reason), do: {:ok, without_events(held)}
  end

  defp placed(conn, {_resource, workload, _source} = applying, held, events, environment) do
    cond do
      not BusProxy.any?(held) ->
        gone(conn, workload, events)

      environment == nil ->
        {:error, @reason, "The environment's EhosEnvironment is not found."}

      true ->
        with {:ok, current} <- current_user(conn, workload, @reason),
             {:ok, held} <- narrowed(conn, applying, held, current),
             do: narrowed_placed(conn, workload, {held, current}, events, environment)
    end
  end

  # Narrowed to a spec that uses no events, as a stalled one's put back: the proxy goes.
  defp narrowed_placed(conn, workload, {held, current}, events, environment) do
    if BusProxy.any?(held),
      do:
        with(
          :ok <- applied_proxy(conn, workload, {held, current}, events, environment),
          do: {:ok, :ok}
        ),
      else: gone(conn, workload, events)
  end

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
  defp narrowed(conn, {resource, workload, source}, held, current) do
    case settled(conn, resource, workload, source) do
      {:ok, true} -> held(resource, [applied_spec(resource, source)])
      {:ok, false} -> {:ok, BusProxy.union(held, holding(current))}
      error -> error
    end
  end

  defp holding(%{held: held}), do: held
  defp holding(_none_or_unreadable), do: %{publishes: [], consumers: []}

  # The Deployment made from the applied spec is complete, with no other pod left, a terminating
  # one included. A pod that ended stays listed until it is collected, and runs nothing.
  defp settled(conn, resource, workload, source) do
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
      observation = Rollout.observe(current, running)

      {:ok,
       observation.made_from == Rollout.made_for(resource, source) and observation.complete? and
         length(running) == observation.wanted and
         not Enum.any?(running, &is_map_key(&1["metadata"], "deletionTimestamp"))}
    end
  end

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
         {:ok, user} <- user(conn, environment, account, current, {workload, held, now}) do
      config =
        BusProxy.config(workload, held, %{
          url: "tls://#{nats.host}:#{nats.port}",
          ca: ca,
          jwt: user.jwt,
          seed: user.seed
        })

      objects_applied(conn, workload, settings, config)
    end
  end

  defp objects_applied(conn, workload, settings, config) do
    objects =
      BusProxy.objects(workload, settings, config, workload.environment_type) ++
        [BusProxy.workload_policy(workload)]

    each(objects, &applied(conn, &1, @reason))
  end

  defp nats_read({:ok, value}), do: {:ok, value}
  defp nats_read({:error, message}), do: {:error, @reason, message}

  defp user(conn, environment, account, current, {workload, held, now}) do
    rights = BusProxy.rights(held)
    revoked = Accounts.revoked(environment, now)
    claims = if is_map(current), do: current.claims

    case Users.next(claims, Nkey.public_key(account), rights, {revoked, now}) do
      :keep ->
        {:ok, current.user}

      :issue ->
        {:ok, Users.issue(account, user_name(workload), rights, now)}

      {:revoke, public_key} ->
        conn
        |> Accounts.revoke(environment, {public_key, claims.issued_at}, now)
        |> issued_after_revocation(account, {workload, rights, now})
    end
  end

  # A user that the account has no room to revoke is kept, and the change waits.
  defp issued_after_revocation(:ok, account, {workload, rights, now}),
    do: {:ok, Users.issue(account, user_name(workload), rights, now)}

  defp issued_after_revocation({_refused, message}, _account, _issuing),
    do: {:error, @reason, message}

  defp user_name(%{application: application, environment: environment}),
    do: "ehos-bus-proxy:#{environment}/#{application}"

  # The user the proxy's configuration holds, with what its JWT says; `:none` when it has no
  # configuration, `:unreadable` when it has one that cannot be read.
  defp current_user(conn, workload, reason) do
    case Kube.current().get(conn, "v1", "Secret", BusProxy.namespace(), BusProxy.name(workload)) do
      {:ok, secret} ->
        {:ok, held_user(secret)}

      {:error, :not_found} ->
        {:ok, :none}

      {:error, error} ->
        {:error, reason, "Secret #{BusProxy.name(workload)}: #{describe(error)}"}
    end
  end

  defp held_user(secret) do
    with {:ok, json} <- BusProxy.config_of(secret),
         {:ok, %{"nats" => %{"jwt" => jwt, "seed" => seed}} = document} when is_binary(seed) <-
           Jason.decode(json),
         {:ok, claims} <- Users.claims(jwt) do
      %{claims: claims, user: %{jwt: jwt, seed: seed}, held: BusProxy.held_of(document)}
    else
      _unreadable -> :unreadable
    end
  end

  # The configuration is applied first and removed last, so a proxy with none has nothing left:
  # one read, on a pass that finds nothing to remove. One that cannot be read names no user to
  # revoke, which is left to expire.
  defp proxy_removed(_conn, _workload, :none, _reason), do: :ok

  defp proxy_removed(conn, workload, :unreadable, reason) do
    Logger.warning(
      "The bus proxy of #{workload.application} in #{workload.environment} goes with its user " <>
        "not revoked: its configuration cannot be read"
    )

    objects_removed(conn, workload, reason)
  end

  defp proxy_removed(conn, workload, %{claims: claims}, reason) do
    with :ok <- revoked_with(conn, workload, {claims.public_key, claims.issued_at}, reason),
         do: objects_removed(conn, workload, reason)
  end

  defp revoked_with(conn, workload, user, reason) do
    case Target.object(conn, workload.environment) do
      # Gone, and its account with it.
      {:ok, nil} ->
        :ok

      {:ok, environment} ->
        conn
        |> Accounts.revoke(environment, user, DateTime.utc_now())
        |> removal_revoked(workload, reason)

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
