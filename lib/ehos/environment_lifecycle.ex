defmodule Ehos.EnvironmentLifecycle do
  @moduledoc """
  Makes and ends environments (D-58, D-98): its creation, from a template for an ephemeral one
  under the installation's caps; the quota of one that is not ephemeral; its removal, as a
  decision of a person or the release command; and an ephemeral environment's expiry, as the
  governance plane's own. An ephemeral environment is taken down whole: what is deployed there
  withdrawn, what names it deleted, its deployments' objects and its secrets deleted once the
  decision commits, and their promotions told of. Any other is refused while anything names it.

  Above every context its decisions reach, so it may ask them: `Ehos.Environments` keeps the
  environment's record, who may decide and its object in the cluster; `Ehos.Applications` the
  application an ephemeral one belongs to; `Ehos.Builds` the build each environment at a cap runs;
  `Ehos.Deployments`, `Ehos.Secrets`, `Ehos.Resources` and `Ehos.Promotions` what names it. The schemas of
  `Ehos.SignIn`, `Ehos.People` and `Ehos.Mail` it deletes rows of are named in its `deps:` too,
  which `boundary` does not check for a schema named in a list.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Applications,
      Ehos.Audit,
      Ehos.Authority,
      Ehos.Builds,
      Ehos.Clock,
      Ehos.Deployments,
      Ehos.Domains,
      Ehos.Environments,
      Ehos.Mail,
      Ehos.People,
      Ehos.Promotions,
      Ehos.Repo,
      Ehos.Resources,
      Ehos.Secrets,
      Ehos.Services,
      Ehos.SignIn
    ],
    exports: [Expirer]

  import Ecto.Query, warn: false

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.VersionInForce
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Authority.RoleBinding
  alias Ehos.Builds
  alias Ehos.Builds.Build
  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments
  alias Ehos.Environments.{Environment, Ephemeral, Templates}
  alias Ehos.Promotions
  alias Ehos.Repo
  alias Ehos.Resources
  alias Ehos.Resources.Binding
  alias Ehos.Secrets
  alias Ehos.Secrets.Secret

  # Checked against the catalogue when this module compiles, so a misspelt name does not compile.
  @manage Authority.capability!("ehos.environment.manage")
  @remove_production Authority.capability!("ehos.environment.remove_production")
  @deploy Authority.capability!("ehos.application.deploy")

  # An arbitrary key for PostgreSQL's advisory lock, "EHEP" in ASCII, under which the caps on
  # ephemeral environments are counted and a new one inserted, so two creations never both pass.
  # The same key as before it moved here, so nodes of either version serialise.
  @ephemeral_lock 0x45484550

  # D-156: at most this many environments are named at a count, which the chart does not bound.
  @listed_at_count 20

  @typedoc "Why creating, changing or removing an environment was refused."
  @type refusal ::
          Environments.refusal()
          | :in_use
          | :schema_too_long
          | :application_required
          | :no_application
          | :no_template
          | :name_not_its_own
          | {:too_many_for_application, at_count()}
          | :template_above_ceiling
          | :ephemeral
          | {:too_many_ephemeral, at_count()}
          | :confirmation_required
          | :extended
          | Ecto.Changeset.t()

  @typedoc """
  What holds a count of ephemeral environments that refused a new one (D-156): the `cap`; the
  first 20 environments that count and that the caller may read, in the order of their names; and
  how many more of those there are.
  """
  @type at_count :: %{cap: pos_integer(), environments: [held()], more: non_neg_integer()}

  @typedoc """
  An ephemeral environment that counts, its application loaded, and the build of its newest
  deployment that may be in force, its `registered_by_person` loaded. The build is nil when that
  deployment names no build, when there is no such deployment, and when the caller may not read the
  builds of that deployment's application, which a deployment identity never does here.
  """
  @type held :: %{environment: Environment.t(), build: Build.t() | nil}

  @doc """
  Creates an environment from its `name` and `type`, and writes its `EhosEnvironment`, as a
  decision of `scope` (D-58).

  The console's person needs `ehos.environment.manage` on the whole platform; the release command
  (`Scope.release/0`) is trusted as the installer. Refused, and recorded as refused, when the name
  is taken or invalid, when an application with a binding of its own would get a schema too long
  for PostgreSQL in it (D-63), when an object of that name is still being removed from the
  cluster, or when the API server refuses the object or cannot be reached.

  An ephemeral environment belongs to an application and is made by `create_ephemeral/2` (D-98):
  asked for here, it is refused as `:application_required`, but to the release command, which may
  still make one that belongs to no application. That one expires (D-133): `expires_in` seconds
  from now, as `create_ephemeral/2` takes it, or the installation's default.
  """
  @spec create(Scope.t() | nil, map()) :: {:ok, Environment.t()} | {:error, refusal()}
  def create(scope, attrs) do
    changeset = Environment.create_changeset(%Environment{}, attrs)

    entry = [
      capability: @manage,
      # A name and a type refused are only what was typed (D-46); ones accepted are shorter.
      details:
        Environments.given(%{
          "name" => attrs[:name] || attrs["name"],
          "type" => attrs[:type] || attrs["type"]
        })
        |> Map.merge(
          case attrs[:expires_in] || attrs["expires_in"] do
            nil -> %{}
            expires_in -> %{"expires_in" => Audit.given(expires_in)}
          end
        )
    ]

    Audit.decide(scope, "environment.create", entry, fn ->
      with :ok <- Environments.permitted(scope),
           :ok <- not_ephemeral(scope, changeset),
           {:ok, changeset} <- expiring(changeset, attrs[:expires_in] || attrs["expires_in"]),
           {:ok, environment} <- Repo.insert(changeset),
           :ok <- fits_beside_applications(environment),
           :ok <- name_free(environment.name),
           :ok <- Environments.written(environment) do
        {:ok, environment,
         details: Map.merge(Environments.details(environment), expiry(environment.expires_at))}
      end
    end)
  end

  defp expiry(nil), do: %{}
  defp expiry(%DateTime{} = at), do: %{"expires_at" => DateTime.to_iso8601(at)}

  @doc """
  Creates an ephemeral environment for an application, from a template, as a decision of `scope`,
  who needs `ehos.application.deploy` on that application (D-98).

  `attrs` holds the environment's `name`, the `application`'s name, the `template`'s name (the
  installation's default when it names none) and `expires_in`, the seconds it lives for (the
  installation's default when nil). The template's resources become the environment's default
  bindings, copied as they are now (D-54), and its row records the application, the template, the
  person and the expiry.

  Refused, and recorded, for an application or a template that is not there, an expiry past the
  installation's maximum, past either cap on how many there are (`Ehos.Environments.Ephemeral`),
  and as `create/2` refuses.

  A refusal at a cap names what holds it (D-156), read under the lock the count is taken under;
  the record keeps the cap, the ids listed and how many more, never a name, ref or title: `{:too_many_for_application, at_count}` lists the
  application's ephemeral environments, and `{:too_many_ephemeral, at_count}` those of the
  installation, each as `scope` may read them. A person or an agent holding a platform capability
  reads them all (D-82); a pull request's credential only its own preview, and any other
  deployment identity none (D-121). Each names the build it runs only to whoever may read the
  builds of that deployment's application (`Ehos.Builds.readable?/2`).
  """
  @spec create_ephemeral(Scope.t() | nil, map()) :: {:ok, Environment.t()} | {:error, refusal()}
  def create_ephemeral(scope, attrs) do
    attrs = Map.new(attrs, fn {key, value} -> {to_string(key), value} end)
    application = application_named(attrs["application"])

    changeset =
      %Environment{}
      |> Environment.create_changeset(Map.put(attrs, "type", "ephemeral"))
      |> Environment.template_entries_changeset(Map.take(attrs, ["template_entries"]))

    entry = [
      capability: @deploy,
      scope: if(application, do: {:application, application.id}, else: :platform),
      details:
        Environments.given(%{
          "name" => attrs["name"],
          "type" => "ephemeral",
          "application" => attrs["application"],
          "template" => attrs["template"],
          "expires_in" => attrs["expires_in"]
        })
        |> Map.merge(Environments.given(Map.take(attrs, ["template_entries"])))
    ]

    scope
    |> Audit.decide("environment.create", entry, fn ->
      now = DateTime.truncate(Ehos.Clock.current().utc_now(), :second)

      with {:ok, application} <- application_given(scope, attrs["application"], application),
           :ok <- Environments.deploys(scope, application.id),
           :ok <- named_for(scope, application, attrs["name"]),
           {:ok, template} <- template_named(attrs["template"]),
           {:ok, quota, limits} <- resources_from(template),
           {:ok, expires_at} <- Ephemeral.expires_at(now, attrs["expires_in"]),
           :ok <- lock_ephemeral(),
           :ok <- under_caps(scope, application),
           {:ok, environment} <-
             changeset
             |> Ecto.Changeset.put_change(:application_id, application.id)
             |> Ecto.Changeset.put_change(:template_id, template.id)
             |> Ecto.Changeset.put_change(:created_by_id, Scope.acting_person(scope).id)
             |> Ecto.Changeset.put_change(:expires_at, expires_at)
             |> Ecto.Changeset.put_change(:quota, quota)
             |> Ecto.Changeset.put_change(:limits, limits)
             |> Ecto.Changeset.put_change(:seed_profile, template.seed_profile)
             |> Repo.insert(),
           :ok <- fits_beside_applications(environment),
           :ok <- name_free(environment.name),
           bound = bind_from(environment, template),
           :ok <- Environments.written(environment) do
        {:ok, environment,
         details:
           Map.merge(Environments.details(environment), %{
             "application" => application.name,
             "template" => template.name,
             "expires_at" => DateTime.to_iso8601(expires_at),
             "bindings" => bound,
             "quota" => quota,
             "seed_profile" => template.seed_profile,
             "template_entries" => environment.template_entries
           })}
      end
    end)
  end

  defp ephemeral, do: from(e in Environments.current(), where: e.type == :ephemeral)

  defp holding(scope, query, cap) do
    query = Environments.readable(scope, query)

    environments =
      Repo.all(from e in query, order_by: e.name, limit: @listed_at_count, preload: :application)

    builds = running(scope, Enum.map(environments, & &1.id))

    %{
      cap: cap,
      environments:
        for(
          environment <- environments,
          do: %{environment: environment, build: Map.get(builds, environment.id)}
        ),
      more: Repo.aggregate(query, :count) - length(environments)
    }
  end

  # The build of the newest deployment that may be in force in each environment, by its id, where
  # `scope` may read the builds of that deployment's application (D-146), which in an environment
  # of no application may be any (D-133): its grants read once for all of them. A deployment
  # identity reads none here.
  defp running(_scope, []), do: %{}
  defp running(%Scope{deployment_identity: %{}}, _environment_ids), do: %{}

  defp running(scope, environment_ids) do
    # Without the commits a run stated before it, which a promotion lists and this does not.
    {builds, preloads} = Builds.shown()

    deployments =
      Repo.all(
        from d in Deployment,
          where: d.environment_id in ^environment_ids and d.state in ^Deployment.in_force(),
          distinct: d.environment_id,
          order_by: [desc: d.inserted_at, desc: d.id],
          preload: [:application]
      )
      |> Repo.preload(build: {builds, preloads})

    readable =
      Builds.readable_ids(scope, Enum.uniq_by(Enum.map(deployments, & &1.application), & &1.id))

    for %{build: %Build{}} = deployment <- deployments,
        deployment.application_id in readable,
        into: %{},
        do: {deployment.environment_id, deployment.build}
  end

  # D-98: the quota and limits the environment gets from its template, copied as its bindings are.
  # A template set within the ceiling may be above it after the chart lowered it: refused, naming
  # why, until the template is changed.
  defp resources_from(template) do
    with {:ok, quota} <- Ephemeral.quota(template.quota),
         {:ok, limits} <- Ephemeral.limits(template.limits, quota) do
      {:ok, quota, limits}
    else
      {:error, why} ->
        {:error, :template_above_ceiling, details: %{"template" => template.name, "why" => why}}
    end
  end

  # A missing application is the request's fault; an unknown one is said so only to whoever may
  # deploy at the whole platform, and is `:forbidden` to anyone else, so a name's existence is not
  # learnt by asking (as `Ehos.Applications` keeps it for submissions).
  defp application_given(_scope, name, _application) when name in [nil, ""],
    do: {:error, :application_required}

  defp application_given(scope, _name, nil) do
    if deploys_everywhere?(scope), do: {:error, :no_application}, else: {:error, :forbidden}
  end

  defp application_given(_scope, _name, application), do: {:ok, application}

  defp deploys_everywhere?(%Scope{person: %{} = person}),
    do: Authority.allowed?(person, @deploy, :platform)

  defp deploys_everywhere?(_scope), do: false

  defp application_named(name) when is_binary(name),
    do: Applications.get_application_by_name(name)

  defp application_named(_name), do: nil

  # D-110: a pipeline names what it makes `<application>-…`, so whether a name is taken tells it
  # only of its own application's names, never another's or production's.
  # D-121: a pull request's credential names only its own preview.
  defp named_for(%Scope{deployment_identity: %{reaches: pinned}}, _application, name)
       when is_binary(pinned) do
    if pinned != "" and name == pinned, do: :ok, else: {:error, :name_not_its_own}
  end

  defp named_for(%Scope{deployment_identity: %{}}, application, name) when is_binary(name) do
    if String.starts_with?(name, application.name <> "-"),
      do: :ok,
      else: {:error, :name_not_its_own}
  end

  defp named_for(%Scope{deployment_identity: %{}}, _application, _name),
    do: {:error, :name_not_its_own}

  defp named_for(_scope, _application, _name), do: :ok

  # Held to share until the environment is made, so a template removed or changed meanwhile is
  # waited for or seen, and what is copied is what the template holds when it commits.
  defp template_named(name) do
    query =
      if is_binary(name) and name != "",
        do: where(Templates.current(), [t], t.name == ^name),
        else: where(Templates.current(), [t], t.default)

    case Repo.one(from t in query, lock: "FOR SHARE") do
      nil -> {:error, :no_template}
      template -> {:ok, Repo.preload(template, bindings: :resource)}
    end
  end

  defp lock_ephemeral do
    _ = Repo.query!("SELECT pg_advisory_xact_lock($1)", [@ephemeral_lock])
    :ok
  end

  # D-98: counted under the lock, so two creations at once never both pass a cap. D-156: a refusal
  # names what holds the cap, read under the same lock, so the record names what the caller was
  # shown of it.
  defp under_caps(scope, application) do
    caps = Ephemeral.settings()
    own = where(ephemeral(), [e], e.application_id == ^application.id)

    cond do
      Repo.aggregate(own, :count) >= caps.per_application ->
        at_count(:too_many_for_application, holding(scope, own, caps.per_application))

      Repo.aggregate(ephemeral(), :count) >= caps.per_installation ->
        at_count(:too_many_ephemeral, holding(scope, ephemeral(), caps.per_installation))

      true ->
        :ok
    end
  end

  # The record keeps the cap, the ids the caller was shown and how many more they may read, never a
  # name, ref or title: what a caller is shown depends on what they may read.
  defp at_count(code, at_count) do
    {:error, {code, at_count},
     details: %{
       "cap" => at_count.cap,
       "listed" => Enum.map(at_count.environments, & &1.environment.id),
       "more" => at_count.more
     }}
  end

  # D-98: the template's resources, as they are now, become the environment's defaults (D-54).
  # D-192: a default on a database the chart marks gone is not copied: a binding there would hold
  # every upgrade until the environment goes. The mark is read again under a lock, so a register
  # that marks it meanwhile waits for this copy, or is seen by it.
  defp bind_from(environment, template) do
    gone = Resources.marked_gone(Enum.map(template.bindings, & &1.resource_id))

    for binding <- template.bindings, not MapSet.member?(gone, binding.resource_id) do
      Repo.insert!(%Binding{
        environment_id: environment.id,
        kind: binding.kind,
        resource_id: binding.resource_id
      })

      %{"kind" => binding.kind, "resource" => binding.resource.name}
    end
  end

  @doc """
  Sets, changes or clears the quota and limits of an environment that is not ephemeral, as a
  decision of `scope`, who needs `ehos.environment.manage` on the whole platform (D-143), and
  writes them into its `EhosEnvironment`, which the operator applies.

  `attrs` holds `quota`, merged key by key over the chart's `environments.quota`, and `limits`,
  which replace the chart's `environments.limits` for each resource they name; either left out is
  kept, and nil, `%{}` or `[]` gives it back to the chart. The result is held to
  `environments.ceiling` (`Ehos.Environments.Quotas.check_own/2`), and refused, as an invalid
  changeset, above it, with limits that are not a container's within it, or naming a CPU limit.

  The decision is taken under the lock every deployment to the environment takes
  (`Deployments.lock_environment/1`), so it and a deployment are decided one after the other.
  A quota below what is deployed there is taken, and its record names the applications whose next
  rollout no longer fits (`Deployments.no_longer_fit/1`); their pods are not stopped.

  Refused for an ephemeral environment, whose quota is its template's (`:ephemeral`), and when the
  API server refuses the object or cannot be reached, which changes nothing.
  """
  @spec set_quota(Scope.t() | nil, Environment.t(), map()) ::
          {:ok, %{environment: Environment.t(), no_longer_fit: [String.t()]}}
          | {:error, refusal()}
  def set_quota(scope, %Environment{} = environment, attrs) do
    attrs = Map.new(attrs, fn {key, value} -> {to_string(key), value} end)

    entry = [
      capability: @manage,
      # What was given, as the record keeps it (D-46).
      details:
        Map.merge(
          Environments.details(environment),
          Environments.given(Map.take(attrs, ["quota", "limits"]))
        )
    ]

    Audit.decide(scope, "environment_quota.set", entry, fn ->
      with :ok <- Environments.permitted(scope),
           :ok <- Deployments.lock_environment(environment),
           %Environment{} = locked <- Environments.lock_current(environment.id, :update),
           :ok <- not_its_templates(locked),
           {:ok, updated} <- locked |> Environment.quota_changeset(attrs) |> Repo.update(),
           :ok <- Environments.written(updated) do
        no_longer_fit = Deployments.no_longer_fit(updated)

        {:ok, %{environment: updated, no_longer_fit: no_longer_fit},
         details: %{
           "was" => %{"quota" => locked.quota, "limits" => locked.limits},
           "became" => %{"quota" => updated.quota, "limits" => updated.limits},
           "no_longer_fit" => no_longer_fit
         }}
      else
        nil -> {:error, :not_found}
        refused -> refused
      end
    end)
  end

  defp not_its_templates(%Environment{type: :ephemeral}), do: {:error, :ephemeral}
  defp not_its_templates(%Environment{}), do: :ok

  # D-98: an ephemeral environment belongs to an application, but one the release command makes.
  defp not_ephemeral(%Scope{via: :release}, _changeset), do: :ok

  defp not_ephemeral(_scope, changeset) do
    if Ecto.Changeset.get_field(changeset, :type) == :ephemeral,
      do: {:error, :application_required},
      else: :ok
  end

  # D-133: an ephemeral environment of no application expires as one of an application does;
  # production never does (D-98). An invalid changeset is left for the insert to refuse with its
  # own errors.
  defp expiring(%Ecto.Changeset{valid?: false} = changeset, _expires_in), do: {:ok, changeset}

  defp expiring(changeset, expires_in) do
    case {Ecto.Changeset.get_field(changeset, :type), expires_in} do
      {:ephemeral, _} ->
        with_expiry(changeset, expires_in)

      {_type, nil} ->
        {:ok, changeset}

      {_type, _given} ->
        {:error, :not_ephemeral}
    end
  end

  defp with_expiry(changeset, expires_in) do
    with {:ok, expires_at} <-
           Ephemeral.expires_at(
             DateTime.truncate(Ehos.Clock.current().utc_now(), :second),
             expires_in
           ),
         do: {:ok, Ecto.Changeset.put_change(changeset, :expires_at, expires_at)}
  end

  # D-63: refused while an application with a binding of its own would get a schema here that
  # PostgreSQL would cut; checked before the object is written, so nothing reaches the cluster.
  defp fits_beside_applications(environment) do
    case Resources.too_long_in(environment.name) do
      [] ->
        :ok

      schemas ->
        details =
          "too_long"
          |> Resources.listed_details(schemas)
          |> Map.put("longest_name", Resources.longest_environment_name())

        {:error, :schema_too_long, details: details}
    end
  end

  # A name made new: its environment's object, and every deployment object that named it, gone.
  defp name_free(name) do
    with :ok <- Environments.not_being_removed(name), do: no_deployment_left(name)
  end

  defp no_deployment_left(name) do
    case Deployments.any_object_in(name) do
      {:ok, false} ->
        :ok

      {:ok, true} ->
        {:error, :being_removed}

      {:error, reason} ->
        {:error, :cluster_refused, details: %{"cluster" => Ehos.Cluster.describe(reason)}}
    end
  end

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
  force, a resource binding, a secret, a deployment that may be in force or a mapped domain
  (D-155), each removed first by its own decision. Refused too when it is already removed, without
  the confirmation, and when the API server refuses the deletion or cannot be reached.
  """
  @spec remove(Scope.t() | nil, Environment.t(), term()) ::
          {:ok, Environment.t()} | {:error, refusal()}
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
          {String.t(), {:ok, Environment.t()} | {:error, refusal()}}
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
          {:ok, Environment.t()} | {:error, refusal()}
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
    with :ok <- unused(environment), do: {:ok, parked_requests_dropped(environment)}
  end

  # D-216: the requests about parked messages the cluster had not taken go with the environment's
  # object, which they were for.
  defp parked_requests_dropped(%Environment{id: id}) do
    case Deployments.drop_parked_requests(id) do
      0 -> %{}
      count -> %{"deleted" => %{"parked_requests" => count}}
    end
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
            # D-188: those its template gave its copies of utility services among them.
            service_agreements: Ehos.Services.Agreement,
            secrets: Secret
          ],
          {count, _} = Repo.delete_all(from r in schema, where: r.environment_id == ^id),
          count > 0,
          into: %{},
          do: {Atom.to_string(what), count}

    # D-216: and the requests about parked messages the cluster had not taken.
    deleted_rows =
      case Deployments.drop_parked_requests(id) do
        0 -> deleted_rows
        count -> Map.put(deleted_rows, "parked_requests", count)
      end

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

    # D-155: a domain mapped there, removed first, as its DNS record is.
    named_by = if Ehos.Domains.mapped_in?(id), do: named_by ++ ["domain_mappings"], else: named_by

    if named_by == [],
      do: :ok,
      else: {:error, :in_use, details: %{"named_by" => named_by}}
  end

  defp iso8601(nil), do: nil
  defp iso8601(%DateTime{} = at), do: DateTime.to_iso8601(at)
end
