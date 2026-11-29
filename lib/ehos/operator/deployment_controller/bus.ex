defmodule Ehos.Operator.DeploymentController.Bus do
  @moduledoc """
  Applies and removes a deployment's bus proxy in `ehos-bus` (D-206): the proxy for what the
  deployment publishes and subscribes to, its NATS user, the rule admitting the workload's pods to
  it, and the installation's pull credential's copy there.

  While pods of two versions may run, the proxy holds both versions' publications and consumers: it
  is narrowed to the applied one's once its `Deployment` is complete with no other pod left. A user
  whose rights narrow, or whose proxy goes, is revoked in the environment's account first
  (`Ehos.Operator.Nats.Accounts.revoke/4`), so a pass that stops after it leaves no wider user
  working, and the next pass finds the user it holds revoked and issues another.
  """

  import Ehos.Operator.DeploymentController.Objects,
    only: [applied: 3, deleted: 6, listed: 6, each: 2, describe: 1, deployment: 2]

  alias Ehos.Operator.DeploymentController.{Egress, Objects, Target}
  alias Ehos.Operator.{BusProxy, Environment, Kube, Rollout, Settings, Workload}
  alias Ehos.Operator.Nats
  alias Ehos.Operator.Nats.{Accounts, Keys, Nkey, Users}

  @reason "BusProxyNotApplied"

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
    with {:ok, settled?} <- settled(conn, resource, workload, source),
         {:ok, held} <- held(resource, source, settled?) do
      placed(conn, workload, held, {settings, Settings.current().nats()}, environment)
    end
  end

  @doc """
  Removes the bus proxy of `workload`, its names, revoking its user first when the installation
  runs events and its environment is there; a failure is `reason`.
  """
  @spec bus_removed(K8s.Conn.t(), Workload.names(), String.t()) :: Objects.result()
  def bus_removed(conn, workload, reason) do
    with :ok <- user_revoked(conn, workload, Settings.current().nats(), reason) do
      removed(conn, workload, reason)
    end
  end

  # The pods that may run are of the applied spec alone once the Deployment made from it is
  # complete, with no other pod left, a terminating one included.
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
      observation = Rollout.observe(current, pods)

      {:ok,
       observation.made_from == Rollout.made_for(resource, source) and observation.complete? and
         length(pods) == observation.wanted and
         not Enum.any?(pods, &is_map_key(&1["metadata"], "deletionTimestamp"))}
    end
  end

  defp read({:ok, found}), do: {:ok, found}
  defp read({:error, error}), do: {:error, @reason, describe(error)}

  defp held(resource, source, settled?) do
    applied = applied_spec(resource, source)

    specs =
      if settled?,
        do: [applied],
        else:
          Enum.uniq(Enum.reject([resource["spec"], applied, last_available(resource)], &is_nil/1))

    case BusProxy.held(resource["spec"]["application"], specs) do
      {:ok, held} -> {:ok, held}
      {:error, message} -> {:error, @reason, message}
    end
  end

  defp applied_spec(_resource, {:spec, spec}), do: spec
  defp applied_spec(_resource, {:restore, spec}), do: spec
  defp applied_spec(resource, :scaled_to_zero), do: resource["spec"]

  defp last_available(resource), do: get_in(resource, ["status", "lastAvailable"])

  defp placed(conn, workload, held, {settings, nats}, environment) do
    cond do
      not BusProxy.any?(held) ->
        with :ok <- bus_removed(conn, workload, @reason), do: {:ok, :ok}

      settings.events == nil or nats == nil ->
        with :ok <- removed(conn, workload, @reason) do
          {:ok,
           {:error, "EventsNotInstalled",
            "The deployment publishes or subscribes to events, which this installation does " <>
              "not run: it is applied with no bus proxy and no EHOS_BUS_URL."}}
        end

      environment == nil ->
        {:error, @reason, "The environment's EhosEnvironment is not found."}

      true ->
        with :ok <- applied_proxy(conn, workload, held, {settings, nats}, environment),
             do: {:ok, :ok}
    end
  end

  # The keys stay in this function: nothing of them reaches a message.
  defp applied_proxy(conn, workload, held, {settings, nats}, environment) do
    %{"metadata" => %{"namespace" => namespace, "uid" => uid}} = environment
    now = DateTime.utc_now()

    with :ok <- Egress.pull_credential(conn, settings, BusProxy.namespace(), @reason),
         {:ok, keys} <- nats_read(Keys.read(conn, namespace)),
         {:ok, ca} <- nats_read(Nats.ca(conn, namespace)),
         {:ok, current} <- current_user(conn, workload),
         account = Keys.account(keys, uid),
         {:ok, user} <- user(conn, environment, account, current, {workload, held, now}) do
      config =
        BusProxy.config(workload, held, %{
          url: "tls://#{nats.host}:#{nats.port}",
          ca: ca,
          jwt: user.jwt,
          seed: user.seed
        })

      with :ok <-
             each(
               BusProxy.objects(workload, settings, config, workload.environment_type),
               &applied(conn, &1, @reason)
             ),
           do: applied(conn, BusProxy.workload_policy(workload), @reason)
    end
  end

  defp nats_read({:ok, value}), do: {:ok, value}
  defp nats_read({:error, message}), do: {:error, @reason, message}

  defp user(conn, environment, account, current, {workload, held, now}) do
    rights = BusProxy.rights(held)
    revoked = Accounts.revoked(environment, now)
    claims = current && current.claims

    case Users.next(claims, Nkey.public_key(account), rights, {revoked, now}) do
      :keep ->
        {:ok, current.user}

      :issue ->
        {:ok, Users.issue(account, user_name(workload), rights, now)}

      {:revoke, public_key} ->
        case Accounts.revoke(conn, environment, public_key, now) do
          :ok -> {:ok, Users.issue(account, user_name(workload), rights, now)}
          {:error, message} -> {:error, @reason, message}
        end
    end
  end

  defp user_name(%{application: application, environment: environment}),
    do: "ehos-bus-proxy:#{environment}/#{application}"

  # The user the proxy's configuration holds, with what its JWT says, or nil when there is none it
  # can read.
  defp current_user(conn, workload) do
    case Kube.current().get(conn, "v1", "Secret", BusProxy.namespace(), BusProxy.name(workload)) do
      {:ok, secret} ->
        {:ok, held_user(secret)}

      {:error, :not_found} ->
        {:ok, nil}

      {:error, error} ->
        {:error, @reason, "Secret #{BusProxy.name(workload)}: #{describe(error)}"}
    end
  end

  defp held_user(secret) do
    with {:ok, json} <- BusProxy.config_of(secret),
         {:ok, %{"nats" => %{"jwt" => jwt, "seed" => seed}}} when is_binary(seed) <-
           Jason.decode(json),
         {:ok, claims} <- Users.claims(jwt) do
      %{claims: claims, user: %{jwt: jwt, seed: seed}}
    else
      _unreadable -> nil
    end
  end

  defp user_revoked(_conn, _workload, nil, _reason), do: :ok

  defp user_revoked(conn, workload, _nats, reason) do
    with {:ok, current} <- current_user(conn, workload) |> reasoned(reason),
         {:ok, environment} <- environment(conn, workload, current, reason) do
      revoke_held(conn, environment, current, reason)
    end
  end

  defp environment(_conn, _workload, nil, _reason), do: {:ok, nil}

  defp environment(conn, workload, _current, reason),
    do: Target.object(conn, workload.environment) |> reasoned(reason)

  defp revoke_held(_conn, nil, _current, _reason), do: :ok
  defp revoke_held(_conn, _environment, nil, _reason), do: :ok

  defp revoke_held(conn, environment, %{claims: claims}, reason) do
    case Accounts.revoke(conn, environment, claims.public_key, DateTime.utc_now()) do
      :ok -> :ok
      {:error, message} -> {:error, reason, message}
    end
  end

  defp reasoned({:ok, value}, _reason), do: {:ok, value}
  defp reasoned({:error, _given, message}, reason), do: {:error, reason, message}

  # The proxy first, so no pod runs on without its rule, then its rule, address and configuration;
  # then the workload's rule to it.
  defp removed(conn, workload, reason) do
    namespace = BusProxy.namespace()
    labels = Workload.labels(workload)

    with :ok <-
           each(BusProxy.kinds(), fn {api_version, kind} ->
             with {:ok, objects} <- listed(conn, api_version, kind, namespace, labels, reason) do
               each(
                 objects,
                 &deleted(conn, api_version, kind, namespace, &1["metadata"]["name"], reason)
               )
             end
           end) do
      policy_removed(conn, workload, reason)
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
