defmodule Ehos.Deployments.Rotation do
  @moduledoc false

  # Rotating a deployment's secrets (D-99): a deployment of its own of the same image and manifest,
  # decided under the locks a deployment takes. Its callers name Ehos.Deployments.

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.{Application, EhosYaml}
  alias Ehos.Audit
  alias Ehos.Deployments.{Cluster, Deployment, Locks, Reads, Realisation}
  alias Ehos.Environments.Environment
  alias Ehos.Landscape
  alias Ehos.Repo
  alias Ehos.Resources
  alias Ehos.Secrets
  alias Ehos.Secrets.Secret

  import Ecto.Query, only: [from: 2]

  require Logger

  # Literal in the queries, so that the partial indexes on these states serve every plan of them.
  @in_force Deployment.in_force()

  @spec rotate(Scope.t(), Ecto.UUID.t(), [Ecto.UUID.t()]) :: [Deployment.t()]
  def rotate(%Scope{} = scope, application_id, environment_ids)
      when is_binary(application_id) and is_list(environment_ids),
      do: scope |> rotated_all(lagging(application_id, environment_ids)) |> realised_later()

  @spec set_secret(Scope.t() | nil, String.t(), Secrets.where(), String.t(), term()) ::
          {:ok, Ehos.Deployments.secret_set()} | {:error, Secrets.refusal()}
  def set_secret(scope, application, where, name, value),
    do: scope |> Secrets.set(application, where, name, value) |> moved_after_setting(scope)

  @spec set_secret_guarded(Scope.t() | nil, String.t(), Secrets.where(), String.t(), term()) ::
          {:ok, Ehos.Deployments.secret_set()} | {:error, Secrets.refusal()}
  def set_secret_guarded(scope, application, where, name, value),
    do:
      scope
      |> Secrets.set_guarded(application, where, name, value)
      |> moved_after_setting(scope)

  # After the setting has committed: what goes wrong moving the deployments leaves the setting as
  # it is, told, and the poller's pass moves them (rotate_lagging/0).
  defp moved_after_setting({:ok, %{secret: secret} = set}, scope) do
    rotated = rotate(scope, secret.application_id, Secrets.where_set(secret))
    {:ok, Map.put(set, :rotated, rotated)}
  rescue
    exception ->
      Logger.error(
        "Moving deployments to a secret's new version: #{inspect(exception.__struct__)}"
      )

      {:ok, Map.put(set, :rotated, [])}
  catch
    kind, _reason ->
      Logger.error("Moving deployments to a secret's new version: #{kind}")
      {:ok, Map.put(set, :rotated, [])}
  end

  defp moved_after_setting(refused, _scope), do: refused

  @spec delete_secret(Scope.t() | nil, String.t(), Secrets.where(), String.t()) ::
          {:ok, Secret.t()} | {:error, Secrets.refusal()}
  def delete_secret(scope, application, where, name),
    do: Secrets.delete(scope, application, where, name, &using/1)

  # D-103: a deployment that may be in force keeps every value it resolved: its spec names each
  # secret's path, pinned or not.
  defp using(path) do
    Repo.all(
      from d in Deployment,
        where: d.state in @in_force,
        where:
          fragment(
            "EXISTS (SELECT 1 FROM jsonb_array_elements(COALESCE(?->'secrets', '[]'::jsonb)) r WHERE r->>'path' = ?)",
            d.spec,
            ^path
          ),
        select: d.id
    )
  end

  @spec rotate_lagging() :: [Deployment.t()]
  def rotate_lagging, do: Scope.governance() |> rotated_all(lagging(nil, nil)) |> realised_later()

  defp rotated_all(scope, pairs) do
    for {application_id, environment_id} <- pairs,
        {:ok, %Deployment{} = deployment} <- [rotated(scope, application_id, environment_id)],
        do: deployment
  end

  # Written after the decisions, off the caller's process, so a setting does not wait for the
  # cluster; a deployment whose task died is written by the poller once it is pending_after old.
  defp realised_later([]), do: []

  defp realised_later(deployments) do
    case Task.Supervisor.start_child(Ehos.Deployments.Rotations, fn ->
           Enum.each(deployments, &Realisation.realised/1)
         end) do
      {:ok, _task} -> :ok
      # At its bound: the poller writes them once they are pending_after old.
      {:error, :max_children} -> :ok
    end

    deployments
  end

  # Each application and environment with a deployment in force given a secret unpinned at an older
  # version than the secret's, or a template's default where the environment now has its own.
  defp lagging(application_id, environment_ids) do
    %{rows: rows} =
      Repo.query!(
        """
        SELECT DISTINCT d.application_id, d.environment_id
        FROM deployments d
        CROSS JOIN LATERAL jsonb_array_elements(COALESCE(d.spec->'secrets', '[]'::jsonb)) r
        WHERE d.state = ANY($1) AND ($2::uuid IS NULL OR d.application_id = $2)
          AND ($3::uuid[] IS NULL OR d.environment_id = ANY($3))
          AND r->>'pinned' = 'false'
          AND (
            EXISTS (SELECT 1 FROM secrets s
                    WHERE s.path = r->>'path' AND s.current_version > (r->>'version')::int)
            OR (r->>'path' LIKE 'templates/%' AND EXISTS (
                SELECT 1 FROM secrets s
                WHERE s.application_id = d.application_id
                  AND s.environment_id = d.environment_id AND s.name = r->>'name'))
          )
        """,
        [
          Enum.map(@in_force, &Atom.to_string/1),
          application_id && Ecto.UUID.dump!(application_id),
          environment_ids && Enum.map(environment_ids, &Ecto.UUID.dump!/1)
        ]
      )

    for [application_id, environment_id] <- rows,
        do: {Ecto.UUID.load!(application_id), Ecto.UUID.load!(environment_id)}
  end

  # Asked first without a lock, so a pair with nothing to move takes none; then decided under a
  # deployment's locks, asked again.
  defp rotated(scope, application_id, environment_id) do
    with %Deployment{} = latest <- latest_in_force(application_id, environment_id),
         %Environment{} = environment <- Repo.get(Environment, environment_id),
         {:ok, _spec} <- rotated_spec(latest, environment, lock: false) do
      Repo.transact(fn -> rotated_locked(scope, latest, environment) end)
    else
      _nothing -> {:ok, nil}
    end
  end

  defp rotated_locked(scope, latest, environment) do
    with {:ok, environment} <- Locks.held(environment, latest.object),
         %Deployment{} = latest <- latest_in_force(latest.application_id, environment.id),
         {:ok, spec} <- rotated_spec(latest, environment, lock: true) do
      rotation_decided(scope, latest, spec)
    else
      _nothing -> {:ok, nil}
    end
  end

  # The spec of `latest` with its unpinned secrets resolved again, its pinned ones as they are, when
  # that moves anything and its pair's latest deployment, in force or not, was not given it already.
  defp rotated_spec(latest, environment, opts) do
    application = %Application{id: latest.application_id}
    {pinned, unpinned} = Enum.split_with(latest.spec["secrets"] || [], & &1["pinned"])
    declared = for secret <- unpinned, do: %EhosYaml.Secret{name: secret["name"]}
    bound = data_as_bound(latest)

    with {:ok, resolved} <- Secrets.resolve(application, environment, declared, opts),
         spec = Cluster.put_secrets(bound, Enum.map(pinned, &kept_secret/1) ++ resolved),
         true <- spec != bound,
         false <- tried?(latest, spec) do
      {:ok, spec}
    else
      _nothing -> :unchanged
    end
  end

  # D-170 (#1743): whether the data was ready is read from the binding again, as a deployment's
  # claim reads it, and not copied from `latest`. "Start again without data" may have forgotten it
  # since, and a rotation that still said it would wait for data that is gone; and `latest`, the
  # first deployment, may not have said it, which its activation has recorded since, and a rotation
  # that did not say it would make an empty schema where the data is gone. Data dropped with its
  # deployment is never said ready (Cluster.put_data/4). Under the lock that forgetting it takes.
  # D-196: and where the register says the data is, into every spec with data.
  defp data_as_bound(%Deployment{spec: %{"data" => %{"reclaim" => _drops} = data} = spec}),
    do: Map.put(spec, "data", Resources.located(data))

  defp data_as_bound(%Deployment{spec: %{"data" => %{"schema" => schema} = data} = spec} = latest) do
    data =
      if Resources.data_ready?(latest.application_id, latest.environment_id, schema),
        do: Map.put(data, "ready", true),
        else: Map.delete(data, "ready")

    Map.put(spec, "data", Resources.located(data))
  end

  defp data_as_bound(%Deployment{spec: spec}), do: spec

  defp kept_secret(secret),
    do: %{
      name: secret["name"],
      path: secret["path"],
      version: secret["version"],
      version_id: secret["versionId"],
      pinned: true
    }

  # A rotation already decided with this spec that failed, or one superseded meanwhile, is not
  # decided again: only a later setting, or a deployment, moves the pair on.
  defp tried?(latest, spec) do
    newest =
      Repo.one(
        from d in Deployment,
          where:
            d.application_id == ^latest.application_id and
              d.environment_id == ^latest.environment_id,
          order_by: [desc: d.inserted_at, desc: d.id],
          limit: 1
      )

    newest.id != latest.id and
      Map.delete(newest.spec || %{}, "deployment") == Map.delete(spec, "deployment")
  end

  defp spec_hosts(spec) do
    for host <- Enum.sort_by(spec["egress"] || [], &{&1["host"], &1["port"]}),
        do: "#{host["host"]}:#{host["port"]}"
  end

  defp rotation_decided(scope, latest, spec) do
    # D-135 (#902): the hosts it puts in force again, as a deployment's record names them.
    hosts = spec_hosts(spec)

    entry = [
      capability: "ehos.secret.manage",
      scope: {:application, latest.application_id, latest.environment_id},
      details:
        if(hosts == [],
          do: %{"replaces" => latest.id},
          else: %{"replaces" => latest.id, "egress" => hosts}
        )
    ]

    Audit.decide(scope, "deployment.rotate", entry, fn ->
      deployment = rotation(latest, spec)

      # D-149: a rotation rolls the workload out again, so the database sessions there end first.
      :ok =
        Ehos.DataAccess.end_for_deployment(
          scope,
          deployment.application_id,
          deployment.environment_id,
          deployment.id
        )

      {:ok, deployment, details: %{"deployment_id" => deployment.id}}
    end)
  end

  defp latest_in_force(application_id, environment_id) do
    Repo.one(
      from d in Reads.in_force_query(application_id),
        where: d.environment_id == ^environment_id,
        limit: 1
    )
  end

  defp rotation(latest, spec) do
    id = Ecto.UUID.generate()

    deployment =
      Repo.insert!(%Deployment{
        id: id,
        application_id: latest.application_id,
        environment_id: latest.environment_id,
        manifest_version_id: latest.manifest_version_id,
        image: latest.image,
        image_digest: latest.image_digest,
        manifest_digest: latest.manifest_digest,
        authority_digest: latest.authority_digest,
        names: latest.names,
        object: latest.object,
        state: :pending,
        spec: Map.put(spec, "deployment", id),
        # D-123: the graph documents of the deployment it replaces, and the versions that one skipped.
        graph_skipped_versions: latest.graph_skipped_versions,
        # D-129: and where its image came from, which a rotation does not change.
        source: latest.source,
        build_id: latest.build_id,
        # D-214: and what it opens to an assistant.
        assistant_document_id: latest.assistant_document_id,
        # D-EI: and what it exports, or why its export is paused.
        ei_export_document_id: latest.ei_export_document_id,
        ei_export_refusal: latest.ei_export_refusal,
        # D-105, #559: the image is still the one its deployer put there, so a rotation keeps the
        # deployer it replaces, whom four eyes compares an approver with, and the identity a
        # pipeline deployed it through (D-110). Whoever set the secret is in `secret.set`'s record.
        deployed_by_id: latest.deployed_by_id,
        deployed_through_id: latest.deployed_through_id,
        # D-188: a utility service's copy in a preview stays the template's.
        from_template_id: latest.from_template_id
      })

    :ok = Landscape.carry(latest, deployment)
    deployment
  end
end
