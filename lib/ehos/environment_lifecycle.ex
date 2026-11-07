defmodule Ehos.EnvironmentLifecycle do
  @moduledoc """
  The decisions that end an environment (D-58, D-100): a removal, as a decision of a person or the
  release command, and an ephemeral environment's expiry, as the governance plane's own. An
  ephemeral environment is taken down whole: what is deployed there withdrawn, what names it
  deleted, its deployments' objects and its secrets deleted once the decision commits, and their
  promotions told of. Any other is refused while anything names it.

  Above every context its decisions reach, so it may ask them: `Ehos.Environments` keeps the
  environment's record, who may remove it and its object in the cluster; `Ehos.Deployments`,
  `Ehos.Secrets`, `Ehos.Resources` and `Ehos.Promotions` what names it. The schemas of
  `Ehos.SignIn`, `Ehos.People` and `Ehos.Mail` it deletes rows of are named in its `deps:` too,
  which `boundary` does not check for a schema named in a list.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Applications,
      Ehos.Audit,
      Ehos.Authority,
      Ehos.Clock,
      Ehos.Deployments,
      Ehos.Environments,
      Ehos.Mail,
      Ehos.People,
      Ehos.Promotions,
      Ehos.Repo,
      Ehos.Resources,
      Ehos.Secrets,
      Ehos.SignIn
    ],
    exports: [Expirer]

  import Ecto.Query, warn: false

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.VersionInForce
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Authority.RoleBinding
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments
  alias Ehos.Environments.Environment
  alias Ehos.Promotions
  alias Ehos.Repo
  alias Ehos.Resources.Binding
  alias Ehos.Secrets
  alias Ehos.Secrets.Secret

  # Checked against the catalogue when this module compiles, so a misspelt name does not compile.
  @manage Authority.capability!("ehos.environment.manage")
  @remove_production Authority.capability!("ehos.environment.remove_production")
  @deploy Authority.capability!("ehos.application.deploy")

  @doc """
  Removes `environment`, as a decision of `scope` (D-58), once `confirm` is its name (D-100): marks
  its row removed and deletes its `EhosEnvironment`, whose finalizer holds it until the operator has
  deleted the namespace.

  Who may: for a production environment, whoever holds `ehos.environment.remove_production`; for
  an ephemeral one, whoever holds `ehos.application.deploy` on its application, or
  `ehos.environment.manage` for one that belongs to none (D-133). The release command confirms
  nothing.

  An ephemeral environment is taken down whole (D-100, D-133): every deployment there that may be
  in force is withdrawn, whichever application it is of, and what names the environment is
  removed with it. Any other is refused while anything names it: a role binding, a version in
  force, a resource binding, a secret or a deployment that may be in force, each removed first by
  its own decision. Refused too when it is already removed, without the confirmation, and when the
  API server refuses the deletion or cannot be reached.
  """
  @spec remove(Scope.t() | nil, Environment.t(), term()) ::
          {:ok, Environment.t()} | {:error, Environments.refusal()}
  def remove(scope, %Environment{} = environment, confirm) do
    entry = [
      capability: removal_capability(environment),
      scope:
        if(environment.application_id,
          do: {:application, environment.application_id},
          else: :platform
        ),
      details: Environments.details(environment)
    ]

    scope
    |> Audit.decide("environment.remove", entry, fn ->
      # Serialised with every binding and deployment there, which lock the row to share it in the
      # transaction that makes something name the environment: nothing can come to name it between
      # the check and the mark. Only this row is held while the cluster is asked. A binding here
      # waits for it while holding the lock every binding takes (D-47), so other bindings wait
      # too, for as long as the cluster takes to answer: at most two of its timeouts.
      with :ok <- Environments.may_remove(scope, environment),
           :ok <- name_confirmed(scope, environment, confirm),
           %Environment{} = locked <- Environments.lock_current(environment.id, :update),
           {:ok, gone} <- taken_down_or_unused(locked),
           :ok <- Environments.delete_object(locked.name) do
        removed =
          locked
          |> Ecto.Changeset.change(removed_at: DateTime.utc_now(:second))
          |> Repo.update!()

        {:ok, removed, details: gone}
      else
        nil -> {:error, :not_found}
        refused -> refused
      end
    end)
    |> after_teardown()
  end

  defp removal_capability(%Environment{type: :production}), do: @remove_production
  defp removal_capability(%Environment{application_id: nil}), do: @manage
  defp removal_capability(%Environment{}), do: @deploy

  # D-100: a person types the name; the release command is a person at a server already.
  defp name_confirmed(%Scope{via: :release}, _environment, _confirm), do: :ok
  defp name_confirmed(_scope, %Environment{name: name}, name), do: :ok
  defp name_confirmed(_scope, _environment, _confirm), do: {:error, :confirmation_required}

  @doc """
  Takes down every ephemeral environment past its expiry (D-98, D-100, D-133), each as its own
  decision of the governance plane, `environment.expire`, as a person's removal takes one down.
  Returns each one's result, by name. While no governance node runs, nothing expires.
  """
  @spec expire_due(DateTime.t()) :: [
          {String.t(), {:ok, Environment.t()} | {:error, Environments.refusal()}}
        ]
  def expire_due(now \\ DateTime.truncate(Ehos.Clock.current().utc_now(), :second)) do
    due =
      Repo.all(
        from e in Environments.current(),
          where: e.type == :ephemeral and not is_nil(e.expires_at) and e.expires_at <= ^now,
          order_by: e.expires_at
      )

    for environment <- due, do: {environment.name, expire(environment, now)}
  end

  @doc """
  Takes down `environment` because it has expired, as the governance plane's own decision
  (`Scope.governance/0`), recorded as `environment.expire` in its application's scope, or the
  platform's for one of no application (D-133). Refused, changing nothing, when it is removed
  meanwhile, has been extended past `now`, or when the cluster refuses; the next pass tries again.
  """
  @spec expire(Environment.t(), DateTime.t()) ::
          {:ok, Environment.t()} | {:error, Environments.refusal()}
  def expire(
        %Environment{} = environment,
        now \\ DateTime.truncate(Ehos.Clock.current().utc_now(), :second)
      ) do
    entry = [
      scope:
        if(environment.application_id,
          do: {:application, environment.application_id},
          else: :platform
        ),
      details:
        Map.put(Environments.details(environment), "expires_at", iso8601(environment.expires_at))
    ]

    Scope.governance()
    |> Audit.decide("environment.expire", entry, fn ->
      with %Environment{} = locked <- Environments.lock_current(environment.id, :update),
           :ok <- due(locked, now),
           {:ok, gone} <- taken_down(locked),
           :ok <- Environments.delete_object(locked.name) do
        removed =
          locked
          |> Ecto.Changeset.change(removed_at: DateTime.utc_now(:second))
          |> Repo.update!()

        {:ok, removed, details: gone}
      else
        nil -> {:error, :not_found}
        refused -> refused
      end
    end)
    |> after_teardown()
  end

  defp after_teardown({:ok, %Environment{} = removed} = result) do
    :ok = Deployments.delete_environment_objects(removed.id)
    # Its own paths: the rest of the queue is the poller's.
    _purged = Secrets.purge_environment(removed.name)
    # #805: the promotions of its candidates, withdrawn with them, are told of: of every
    # application deployed there, in one of no application (D-133).
    for application_id <- deployed_applications(removed),
        do: :ok = Promotions.decided(application_id)

    result
  end

  defp after_teardown(refused), do: refused

  defp deployed_applications(%Environment{application_id: nil, id: id}),
    do:
      Repo.all(
        from d in Deployment,
          where: d.environment_id == ^id,
          distinct: true,
          select: d.application_id
      )

  defp deployed_applications(%Environment{application_id: id}), do: [id]

  defp due(%Environment{expires_at: %DateTime{} = expires_at}, now) do
    if DateTime.compare(expires_at, now) == :gt, do: {:error, :extended}, else: :ok
  end

  defp due(_environment, _now), do: {:error, :not_ephemeral}

  # D-100, D-133: an ephemeral environment is taken down whole, whichever applications are deployed
  # there; any other is refused while anything names it (D-58).
  defp taken_down_or_unused(%Environment{type: :ephemeral} = environment),
    do: taken_down(environment)

  defp taken_down_or_unused(environment) do
    with :ok <- unused(environment), do: {:ok, %{}}
  end

  # D-100, D-101: in the removal's transaction, under the environment's row: every deployment that
  # may be in force there withdrawn, and what names the environment and means nothing without it
  # deleted. Its resource bindings stay, the environment removed, so no other binding takes their
  # schemas' names while the operator drops them; `Ehos.Deployments.settle_teardowns/2` deletes
  # them once no deployment object names their schemas. Nothing here touches a deployment's object:
  # those are deleted once this commits (`Ehos.Deployments.delete_environment_objects/1`), as a deployment's are
  # written once it commits, so data is never dropped for a decision that rolled back. Deployments
  # wait for the row (they share it), and find the environment removed.
  #
  # #503: its secrets go with it, their paths queued and their values deleted in OpenBao once this
  # commits (`Ehos.Secrets.purge/1`), as its objects are.
  defp taken_down(%Environment{id: id}) do
    :ok =
      Secrets.queued(Repo.all(from s in Secret, where: s.environment_id == ^id, select: s.path))

    now = DateTime.utc_now()

    {_count, rows} =
      Repo.update_all(
        from(d in Deployment,
          where: d.environment_id == ^id and d.state in ^Deployment.in_force(),
          select: {d.id, d.application_id}
        ),
        set: [state: :withdrawn, updated_at: now]
      )

    withdrawn = Enum.map(rows, &elem(&1, 0))

    # D-105: a candidate taken down no longer is one, and its promotion is withdrawn with it.
    promotions = Deployments.withdraw_with_candidates(withdrawn)

    schemas =
      Repo.all(
        from b in Binding,
          where: b.environment_id == ^id and not is_nil(b.schema),
          select: b.schema
      )

    deleted_rows =
      for {what, schema} <- [
            versions_in_force: VersionInForce,
            role_bindings: RoleBinding,
            sign_in_agreements: Ehos.SignIn.Agreement,
            people_agreements: Ehos.People.Agreement,
            mail_agreements: Ehos.Mail.Agreement,
            secrets: Secret
          ],
          {count, _} = Repo.delete_all(from r in schema, where: r.environment_id == ^id),
          count > 0,
          into: %{},
          do: {Atom.to_string(what), count}

    {:ok,
     %{
       "withdrawn" => withdrawn,
       # D-133: whose they were, several applications' in an environment of no application.
       "applications" => rows |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.sort(),
       "promotions_withdrawn" => Enum.map(promotions, & &1.id),
       "deleted" => deleted_rows,
       "schemas" => schemas
     }}
  end

  defp unused(%Environment{id: id}) do
    named_by =
      for {what, query} <- [
            role_bindings: RoleBinding,
            versions_in_force: VersionInForce,
            resource_bindings: Binding,
            # #503: a secret is deleted first, by its own decision, as a binding is.
            secrets: Secret,
            # D-58 says it, and D-100 checks it: a deployment that may be in force.
            deployments: from(d in Deployment, where: d.state in ^Deployment.in_force()),
            # D-105: a promotion waiting to reach it, withdrawn first.
            promotions: from(p in Deployments.Promotion, where: p.state == :requested)
          ],
          Repo.exists?(from r in query, where: r.environment_id == ^id),
          do: Atom.to_string(what)

    if named_by == [],
      do: :ok,
      else: {:error, :in_use, details: %{"named_by" => named_by}}
  end

  defp iso8601(nil), do: nil
  defp iso8601(%DateTime{} = at), do: DateTime.to_iso8601(at)
end
