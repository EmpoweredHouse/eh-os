defmodule Ehos.Environments do
  @moduledoc """
  The environments EHOS knows about, and their objects in the cluster (D-55, D-58).

  An environment is a row that bindings and credentials name, and an `EhosEnvironment` object in
  `ehos-system`, which the operator realises as the namespace `ehos-env-<name>`. Creating one,
  extending one and removing one are decisions, each recorded, allowed or refused. The object is
  written inside the decision's transaction, so an API server that refuses it or cannot be reached
  refuses the decision and changes nothing here.

  Who decides (D-98, D-100):

    * a production environment is created by whoever holds `ehos.environment.manage` on the whole
      platform, and removed only by whoever holds `ehos.environment.remove_production` there;
    * an ephemeral environment belongs to one application, and whoever holds
      `ehos.application.deploy` on it creates it from a template (`create_ephemeral/2`), extends
      it (`extend/3`) and removes it; the installation caps how many there are
      (`Ehos.Environments.Ephemeral`);
    * an ephemeral environment of no application, which only the release command makes (and
      which one made before D-98 is), is extended and removed by whoever holds
      `ehos.environment.manage` on the whole platform (D-133).

  Removing an ephemeral environment, or its expiry, takes it down whole: every deployment there
  withdrawn, whichever application it is of (D-100, D-133).

  A person removing an environment confirms it by its name, so none is removed by a stray click
  (D-100).

  A removed environment keeps its row, which the audit record references, with `removed_at` set.
  Every function here that finds or lists environments leaves it out, and its name is free again
  once its object is gone from the cluster (D-58).
  """

  use Boundary,
    deps: [Ehos.Accounts, Ehos.Audit, Ehos.Authority, Ehos.Clock, Ehos.Repo],
    exports: [
      Cluster,
      Environment,
      Ephemeral,
      Expirer,
      Quotas,
      Template,
      TemplateBinding,
      TemplatePeopleAgreement,
      TemplateRoleEntry,
      Templates
    ],
    dirty_xrefs: [
      Ehos.Applications,
      Ehos.Applications.Application,
      Ehos.Builds,
      Ehos.Builds.Build,
      Ehos.Deployments,
      Ehos.Deployments.Cluster,
      Ehos.Deployments.Deployment,
      Ehos.Deployments.Promotion,
      Ehos.Promotions,
      Ehos.Resources,
      Ehos.Resources.Binding,
      Ehos.Resources.Resource,
      Ehos.Secrets,
      Ehos.Secrets.Secret
    ]

  import Ecto.Query, warn: false

  require Logger

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.VersionInForce
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Authority.RoleBinding
  alias Ehos.Builds
  alias Ehos.Builds.Build
  alias Ehos.Deployments.Deployment
  alias Ehos.Environments.{Cluster, Environment, Ephemeral, Templates}
  alias Ehos.Repo
  alias Ehos.Resources
  alias Ehos.Secrets
  alias Ehos.Secrets.Secret

  # Checked against the catalogue when this module compiles, so a misspelt name does not compile.
  @manage Authority.capability!("ehos.environment.manage")
  @remove_production Authority.capability!("ehos.environment.remove_production")
  @deploy Authority.capability!("ehos.application.deploy")

  # D-101: how long after a teardown a write of its deployment's object that passed its check
  # before the teardown committed has landed: a write is answered or abandoned within
  # `Ehos.Deployments.Cluster.timeout/0`, five seconds, and a minute leaves room for a slow node.
  @writes_landed_after 60

  # An arbitrary key for PostgreSQL's advisory lock, "EHEP" in ASCII, under which the caps on
  # ephemeral environments are counted and a new one inserted, so two creations never both pass.
  @ephemeral_lock 0x45484550

  # D-156: at most this many environments are named at a count, which the chart does not bound.
  @listed_at_count 20

  @typedoc "Why creating or removing an environment was refused."
  @type refusal ::
          :forbidden
          | :not_found
          | :being_removed
          | :in_use
          | :cluster_refused
          | :schema_too_long
          | :application_required
          | :no_application
          | :no_template
          | :not_ephemeral
          | :name_not_its_own
          | :expiry_too_long
          | :invalid_expiry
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

  @doc "The environments that are not removed, as a query to build on."
  @spec current() :: Ecto.Query.t()
  def current, do: from(e in Environment, where: is_nil(e.removed_at))

  @doc "Whether `scope`'s person may create and remove environments."
  @spec manage?(Scope.t() | nil) :: boolean()
  def manage?(%Scope{person: person}), do: Authority.allowed?(person, @manage, :platform)
  def manage?(nil), do: false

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
        given(%{"name" => attrs[:name] || attrs["name"], "type" => attrs[:type] || attrs["type"]})
        |> Map.merge(
          case attrs[:expires_in] || attrs["expires_in"] do
            nil -> %{}
            expires_in -> %{"expires_in" => Audit.given(expires_in)}
          end
        )
    ]

    Audit.decide(scope, "environment.create", entry, fn ->
      with :ok <- permitted(scope),
           :ok <- not_ephemeral(scope, changeset),
           {:ok, changeset} <- expiring(changeset, attrs[:expires_in] || attrs["expires_in"]),
           {:ok, environment} <- Repo.insert(changeset),
           :ok <- fits_beside_applications(environment),
           :ok <- name_free(environment.name),
           :ok <- written(environment) do
        {:ok, environment,
         details: Map.merge(details(environment), expiry(environment.expires_at))}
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
        given(%{
          "name" => attrs["name"],
          "type" => "ephemeral",
          "application" => attrs["application"],
          "template" => attrs["template"],
          "expires_in" => attrs["expires_in"]
        })
        |> Map.merge(given(Map.take(attrs, ["template_entries"])))
    ]

    scope
    |> Audit.decide("environment.create", entry, fn ->
      now = DateTime.truncate(Ehos.Clock.current().utc_now(), :second)

      with {:ok, application} <- application_given(scope, attrs["application"], application),
           :ok <- deploys(scope, application),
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
           :ok <- written(environment) do
        {:ok, environment,
         details:
           Map.merge(details(environment), %{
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

  defp ephemeral, do: from(e in current(), where: e.type == :ephemeral)

  defp holding(scope, query, cap) do
    query = readable(scope, query)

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

  # D-121: a pull request's credential reads only its own preview, and any other deployment
  # identity none, at either count, so a pipeline learns no other run's names. A person or an
  # agent reads them all once they hold a platform capability (D-82), as the Environments page
  # lists them.
  defp readable(%Scope{deployment_identity: %{application_id: app, reaches: pinned}}, query)
       when is_binary(pinned) and pinned != "",
       do: where(query, [e], e.application_id == ^app and e.name == ^pinned)

  defp readable(%Scope{deployment_identity: %{}}, query), do: where(query, false)

  defp readable(scope, query) do
    if reads_environments?(scope, Authority.platform_capabilities()),
      do: query,
      else: where(query, false)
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
    do: Ehos.Applications.get_application_by_name(name)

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

  # A person, or a deployment identity, which Ehos.Authority allows only its own application (D-110).
  defp deploys(scope, application) do
    case Scope.principal(scope) do
      nil ->
        {:error, :forbidden}

      principal ->
        if Authority.allowed?(principal, @deploy, {:application, application.id}),
          do: :ok,
          else: {:error, :forbidden}
    end
  end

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
  defp bind_from(environment, template) do
    for binding <- template.bindings do
      Repo.insert!(%Ehos.Resources.Binding{
        environment_id: environment.id,
        kind: binding.kind,
        resource_id: binding.resource_id
      })

      %{"kind" => binding.kind, "resource" => binding.resource.name}
    end
  end

  @doc """
  Extends an ephemeral environment's life to `expires_in` seconds from now, at most the
  installation's maximum, or its default when nil, as a decision of `scope`, who needs
  `ehos.application.deploy` on its application (D-98), or `ehos.environment.manage` on the whole
  platform for one that belongs to none (D-133), which an extension gives an expiry if it had none.
  It may be extended again and again; each time its life is counted from then. Refused for a
  production environment (`:not_ephemeral`).
  """
  @spec extend(Scope.t() | nil, Environment.t(), term()) ::
          {:ok, Environment.t()} | {:error, refusal()}
  def extend(scope, %Environment{} = environment, expires_in) do
    entry = [
      capability: extension_capability(environment),
      scope:
        if(environment.application_id,
          do: {:application, environment.application_id},
          else: :platform
        ),
      details: Map.put(details(environment), "expires_in", Audit.given(expires_in))
    ]

    Audit.decide(scope, "environment.extend", entry, fn ->
      with %Environment{} = locked <- lock_current(environment.id, :update),
           :ok <- may_extend(scope, locked),
           {:ok, expires_at} <-
             Ephemeral.expires_at(
               DateTime.truncate(Ehos.Clock.current().utc_now(), :second),
               expires_in
             ) do
        extended = locked |> Ecto.Changeset.change(expires_at: expires_at) |> Repo.update!()

        {:ok, extended,
         details: %{
           "expires_at" => DateTime.to_iso8601(expires_at),
           "was" => iso8601(locked.expires_at)
         }}
      else
        nil -> {:error, :not_found}
        refused -> refused
      end
    end)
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
  (`Ehos.Deployments.lock_environment/1`), so it and a deployment are decided one after the other.
  A quota below what is deployed there is taken, and its record names the applications whose next
  rollout no longer fits (`Ehos.Deployments.no_longer_fit/1`); their pods are not stopped.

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
      details: Map.merge(details(environment), given(Map.take(attrs, ["quota", "limits"])))
    ]

    Audit.decide(scope, "environment_quota.set", entry, fn ->
      with :ok <- permitted(scope),
           :ok <- Ehos.Deployments.lock_environment(environment),
           %Environment{} = locked <- lock_current(environment.id, :update),
           :ok <- not_its_templates(locked),
           {:ok, updated} <- locked |> Environment.quota_changeset(attrs) |> Repo.update(),
           :ok <- written(updated) do
        no_longer_fit = Ehos.Deployments.no_longer_fit(updated)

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

  defp owner(%Environment{application_id: nil}), do: {:error, :not_ephemeral}

  defp owner(%Environment{application: %Ehos.Applications.Application{} = application}),
    do: {:ok, application}

  defp owner(%Environment{application_id: id}),
    do: {:ok, Repo.get!(Ehos.Applications.Application, id)}

  # D-98: a deployer of its application, reaching it; D-133: one of no application, its manager.
  defp may_extend(scope, %Environment{type: :ephemeral, application_id: nil}),
    do: permitted(scope)

  defp may_extend(scope, environment) do
    with {:ok, application} <- owner(environment),
         :ok <- deploys(scope, application),
         do: reached(scope, environment)
  end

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
  # schemas' names while the operator drops them; `settle_teardowns/2` deletes them once no
  # deployment object names their schemas. Nothing here touches a deployment's object: those are
  # deleted once this commits (`deployment_objects_deleted/1`), as a deployment's are written once
  # it commits, so data is never dropped for a decision that rolled back. Deployments wait for the
  # row (they share it), and find the environment removed.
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
    promotions = Ehos.Deployments.withdraw_with_candidates(withdrawn)

    schemas =
      Repo.all(
        from b in Ehos.Resources.Binding,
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

  # D-100, D-101: once the teardown has committed, each object one of its deployments wrote is
  # deleted, whose finalizer drops its data: whatever that deployment's state, a failed one
  # included, which nothing else would delete. An object is found by the deployment its spec names,
  # never by its name: `<application>-<environment>` is another pair's too (app `a-b` in `c`, app
  # `a` in `b-c`), and that one's live object may hold the name now. One the cluster refuses, or a
  # listing that fails, is left to the poller's next pass (`settle_teardowns/2`); either way the
  # decision stands.
  defp deployment_objects_deleted(%Environment{id: id}) do
    ids = MapSet.new(Repo.all(from d in Deployment, where: d.environment_id == ^id, select: d.id))

    _deleted =
      case MapSet.size(ids) > 0 && Ehos.Deployments.Cluster.current().deployment_objects() do
        false ->
          []

        {:ok, listed} ->
          for {object, deployment} <- by_deployment(listed),
              MapSet.member?(ids, deployment),
              do: deployment_object_deleted(object)

        {:error, reason} ->
          Logger.warning(
            "The deployment objects were not listed, and are on the next pass: " <>
              Ehos.Cluster.describe(reason)
          )
      end

    :ok
  end

  defp deployment_object_deleted(object) do
    case Ehos.Deployments.Cluster.current().delete_deployment(object) do
      :ok ->
        :ok

      {:error, reason} ->
        Logger.warning(
          "The deployment object #{object} was not deleted, and is on the next pass: " <>
            Ehos.Cluster.describe(reason)
        )
    end
  end

  @doc """
  Finishes the teardowns the cluster has not caught up with (D-100, D-101), from the
  `EhosDeployment` objects the poller listed: deletes each object, not being deleted, whose spec
  names a deployment of a removed environment, as one the writer wrote after the teardown, or one
  whose deletion was refused; and deletes the resource bindings of removed environments whose
  schema no object names any more, which kept those names reserved while the operator dropped
  them. Returns what it deleted.

  An object is matched by the deployment its spec names, never by its name alone: an environment's
  name comes back once it is removed, and the same application deployed in a new environment of
  that name writes an object of the same name.

  `listed_at` is when the objects were listed. A binding is released only for an environment
  removed a minute or more before then: a write that passed its check before the teardown committed
  has landed by then, so an object it wrote is in the listing, and its schema stays reserved.
  """
  @spec settle_teardowns(%{String.t() => map()}, DateTime.t()) :: %{
          objects: [String.t()],
          bindings: non_neg_integer()
        }
  def settle_teardowns(objects, listed_at \\ DateTime.utc_now()) when is_map(objects) do
    live = by_deployment(objects)

    torn_down =
      Repo.all(
        from d in Deployment,
          join: e in assoc(d, :environment),
          where: d.id in ^Map.values(live) and not is_nil(e.removed_at),
          select: d.id
      )
      |> MapSet.new()

    left =
      for {name, id} <- live,
          MapSet.member?(torn_down, id),
          Ehos.Deployments.Cluster.current().delete_deployment(name) == :ok,
          do: name

    named =
      for {_name, object} <- objects,
          schema = get_in(object, ["spec", "data", "schema"]),
          do: schema

    {released, _} =
      Repo.delete_all(
        from b in Ehos.Resources.Binding,
          join: e in assoc(b, :environment),
          where: e.removed_at <= ^DateTime.add(listed_at, -@writes_landed_after, :second),
          where: is_nil(b.schema) or b.schema not in ^named
      )

    %{objects: left, bindings: released}
  end

  # The objects not being deleted, each with the deployment its spec names: what a teardown's
  # objects are found by (D-101), never their names.
  defp by_deployment(objects) do
    for {name, object} <- objects,
        not is_map_key(object["metadata"] || %{}, "deletionTimestamp"),
        {:ok, id} <- [Ecto.UUID.cast(get_in(object, ["spec", "deployment"]))],
        into: %{},
        do: {name, id}
  end

  @doc """
  Takes down every ephemeral environment past its expiry (D-98, D-100, D-133), each as its own
  decision of the governance plane, `environment.expire`, as a person's removal takes one down.
  Returns each one's result, by name. While no governance node runs, nothing expires.
  """
  @spec expire_due(DateTime.t()) :: [{String.t(), {:ok, Environment.t()} | {:error, refusal()}}]
  def expire_due(now \\ DateTime.truncate(Ehos.Clock.current().utc_now(), :second)) do
    due =
      Repo.all(
        from e in current(),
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
  @spec expire(Environment.t(), DateTime.t()) :: {:ok, Environment.t()} | {:error, refusal()}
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
      details: Map.put(details(environment), "expires_at", iso8601(environment.expires_at))
    ]

    Scope.governance()
    |> Audit.decide("environment.expire", entry, fn ->
      with %Environment{} = locked <- lock_current(environment.id, :update),
           :ok <- due(locked, now),
           {:ok, gone} <- taken_down(locked),
           :ok <- deleted(locked.name) do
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
    :ok = deployment_objects_deleted(removed)
    # Its own paths: the rest of the queue is the poller's.
    _purged = Secrets.purge_environment(removed.name)
    # #805: the promotions of its candidates, withdrawn with them, are told of: of every
    # application deployed there, in one of no application (D-133).
    for application_id <- deployed_applications(removed),
        do: :ok = Ehos.Promotions.decided(application_id)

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

  defp iso8601(nil), do: nil
  defp iso8601(%DateTime{} = at), do: DateTime.to_iso8601(at)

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
          {:ok, Environment.t()} | {:error, refusal()}
  def remove(scope, %Environment{} = environment, confirm) do
    entry = [
      capability: removal_capability(environment),
      scope:
        if(environment.application_id,
          do: {:application, environment.application_id},
          else: :platform
        ),
      details: details(environment)
    ]

    scope
    |> Audit.decide("environment.remove", entry, fn ->
      # Serialised with every binding and deployment there, which lock the row to share it in the
      # transaction that makes something name the environment: nothing can come to name it between
      # the check and the mark. Only this row is held while the cluster is asked. A binding here
      # waits for it while holding the lock every binding takes (D-47), so other bindings wait
      # too, for as long as the cluster takes to answer: at most two of its timeouts.
      with :ok <- may_remove(scope, environment),
           :ok <- name_confirmed(scope, environment, confirm),
           %Environment{} = locked <- lock_current(environment.id, :update),
           {:ok, gone} <- taken_down_or_unused(locked),
           :ok <- deleted(locked.name) do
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

  defp extension_capability(%Environment{type: :ephemeral, application_id: nil}), do: @manage
  defp extension_capability(%Environment{}), do: @deploy

  defp removal_capability(%Environment{type: :production}), do: @remove_production
  defp removal_capability(%Environment{application_id: nil}), do: @manage
  defp removal_capability(%Environment{}), do: @deploy

  @doc """
  The applications `scope`'s person may make ephemeral environments for, in the order of their
  names: every application for one holding `ehos.application.deploy` on the whole platform, else
  those they hold it on (D-98). A binding to one application in one environment makes none.
  """
  @spec ephemeral_applications(Scope.t() | nil) :: [Ehos.Applications.Application.t()]
  def ephemeral_applications(%Scope{person: %{} = person}) do
    held = Authority.scopes(person, @deploy)

    query =
      if :platform in held do
        from(a in Ehos.Applications.Application)
      else
        ids = for {:application, id} <- held, do: id
        from(a in Ehos.Applications.Application, where: a.id in ^ids)
      end

    Repo.all(from a in query, order_by: a.name)
  end

  def ephemeral_applications(_scope), do: []

  @doc """
  Whether `scope` may make an ephemeral environment of `application` now (D-98, D-156): it may
  deploy the application, as `create_ephemeral/2` asks, and the installation has an environment
  template to make it from. The console offers making one only then.
  """
  @spec makes_ephemeral?(Scope.t() | nil, Ehos.Applications.Application.t()) :: boolean()
  def makes_ephemeral?(scope, %Ehos.Applications.Application{} = application),
    do: deploys(scope, application) == :ok and Repo.exists?(Templates.current())

  @doc """
  Whether `scope` may extend `environment`: an ephemeral one, by a deployer of its application, or
  by whoever holds `ehos.environment.manage` for one of no application (D-133).
  """
  @spec extend?(Scope.t() | nil, Environment.t()) :: boolean()
  def extend?(scope, %Environment{type: :ephemeral} = environment),
    do: may_extend(scope, environment) == :ok

  def extend?(_scope, _environment), do: false

  @doc """
  Whether `scope` may remove `environment` (D-100), as `remove/3` asks before anything else: the
  console offers removal only to those who may.
  """
  @spec remove?(Scope.t() | nil, Environment.t()) :: boolean()
  def remove?(scope, environment), do: may_remove(scope, environment) == :ok

  defp may_remove(%Scope{via: :release}, _environment), do: :ok

  defp may_remove(%Scope{person: %{} = person}, %Environment{type: :production}) do
    if Authority.allowed?(person, @remove_production, :platform),
      do: :ok,
      else: {:error, :forbidden}
  end

  # Asked of the scope alone: EhosWeb.EnvironmentsLive.removable_on_own_page/2 asks it once for
  # every environment of no application.
  defp may_remove(scope, %Environment{type: :ephemeral, application_id: nil}),
    do: permitted(scope)

  defp may_remove(scope, %Environment{type: :ephemeral} = environment) do
    {:ok, application} = owner(environment)

    with :ok <- deploys(scope, application), do: reached(scope, environment)
  end

  defp may_remove(_scope, _environment), do: {:error, :forbidden}

  # D-121: a pull request's credential acts on its own preview alone, whichever way it was found.
  defp reached(%Scope{deployment_identity: %{reaches: pinned}}, %Environment{name: name})
       when is_binary(pinned) and pinned != name,
       do: {:error, :not_found}

  defp reached(_scope, _environment), do: :ok

  # D-100: a person types the name; the release command is a person at a server already.
  defp name_confirmed(%Scope{via: :release}, _environment, _confirm), do: :ok
  defp name_confirmed(_scope, %Environment{name: name}, name), do: :ok
  defp name_confirmed(_scope, _environment, _confirm), do: {:error, :confirmation_required}

  @doc """
  Locks the environment with this id for the rest of the transaction, `:share` for a decision
  that makes something name it, `:update` to remove it, and returns it, or nil when it is removed or does not exist. A
  removal waits for the transaction, and one that committed first is seen.
  """
  @spec lock_current(Ecto.UUID.t(), :share | :update) :: Environment.t() | nil
  def lock_current(id, mode \\ :share)

  def lock_current(id, :share),
    do: Repo.one(from e in current(), where: e.id == ^id, lock: "FOR SHARE")

  def lock_current(id, :update),
    do: Repo.one(from e in current(), where: e.id == ^id, lock: "FOR UPDATE")

  defp permitted(%Scope{via: :release}), do: :ok

  defp permitted(scope) do
    if manage?(scope), do: :ok, else: {:error, :forbidden}
  end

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
        with {:ok, expires_at} <-
               Ephemeral.expires_at(
                 DateTime.truncate(Ehos.Clock.current().utc_now(), :second),
                 expires_in
               ),
             do: {:ok, Ecto.Changeset.put_change(changeset, :expires_at, expires_at)}

      {_type, nil} ->
        {:ok, changeset}

      {_type, _given} ->
        {:error, :not_ephemeral}
    end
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

  # D-58: a name comes back only once the cluster has removed the environment that had it; D-100:
  # and every deployment that was in it, whose finalizer drops its data, so a name comes back with
  # nothing of the environment that had it.
  defp not_being_removed(name) do
    case Cluster.current().environment_status(name) do
      {:ok, %{deleting: true}} -> {:error, :being_removed}
      # Left by a creation whose commit failed: the object is written over.
      {:ok, _status} -> :ok
      {:error, :not_found} -> :ok
      error -> cluster(error)
    end
  end

  # A name made new: its environment's object, and every deployment object that named it, gone.
  defp name_free(name) do
    with :ok <- not_being_removed(name), do: no_deployment_left(name)
  end

  defp no_deployment_left(name) do
    case Ehos.Deployments.Cluster.current().deployment_objects() do
      {:ok, objects} -> if names?(objects, name), do: {:error, :being_removed}, else: :ok
      error -> cluster(error)
    end
  end

  defp names?(objects, name),
    do: Enum.any?(objects, fn {_name, object} -> object["spec"]["environment"] == name end)

  # A write that timed out may have been made all the same: the object says whether it was, so
  # the decision records what the cluster holds rather than what the call answered.
  defp written(environment) do
    case Cluster.current().apply_environment(environment) do
      {:error, :timeout} = timeout ->
        type = Atom.to_string(environment.type)
        confirmed(environment.name, timeout, &match?({:ok, %{deleting: false, type: ^type}}, &1))

      result ->
        cluster(result)
    end
  end

  defp deleted(name) do
    case Cluster.current().delete_environment(name) do
      {:error, :timeout} = timeout ->
        confirmed(name, timeout, fn
          {:ok, %{deleting: true}} -> true
          {:error, :not_found} -> true
          _still_there -> false
        end)

      result ->
        cluster(result)
    end
  end

  defp confirmed(name, timeout, done?) do
    if done?.(Cluster.current().environment_status(name)), do: :ok, else: cluster(timeout)
  end

  defp unused(%Environment{id: id}) do
    named_by =
      for {what, query} <- [
            role_bindings: RoleBinding,
            versions_in_force: VersionInForce,
            resource_bindings: Ehos.Resources.Binding,
            # #503: a secret is deleted first, by its own decision, as a binding is.
            secrets: Secret,
            # D-58 says it, and D-100 checks it: a deployment that may be in force.
            deployments: from(d in Deployment, where: d.state in ^Deployment.in_force()),
            # D-105: a promotion waiting to reach it, withdrawn first.
            promotions: from(p in Ehos.Deployments.Promotion, where: p.state == :requested)
          ],
          Repo.exists?(from r in query, where: r.environment_id == ^id),
          do: Atom.to_string(what)

    if named_by == [],
      do: :ok,
      else: {:error, :in_use, details: %{"named_by" => named_by}}
  end

  defp cluster(:ok), do: :ok

  defp cluster({:error, reason}),
    do: {:error, :cluster_refused, details: %{"cluster" => Ehos.Cluster.describe(reason)}}

  defp details(%Environment{} = environment) do
    %{
      "environment_id" => environment.id,
      "name" => environment.name,
      "type" => Atom.to_string(environment.type)
    }
  end

  @doc """
  What the operator last reported about each environment's object, by name, or
  `{:error, reason}` when the cluster cannot be asked. An environment with no object has no entry.
  """
  @spec statuses() :: {:ok, %{String.t() => Cluster.status()}} | {:error, Ehos.Cluster.error()}
  def statuses, do: Cluster.current().environment_statuses()

  @doc "What the operator last reported about the environment `name`'s object."
  @spec status(String.t()) :: {:ok, Cluster.status()} | {:error, Ehos.Cluster.error()}
  def status(name), do: Cluster.current().environment_status(name)

  @doc """
  Writes the object of every environment that is not removed, and returns each one's result, by
  name.

  For an installation upgraded from before 0.3.0, whose environments are rows with no object: nothing
  else writes one, and such an environment cannot be created again while its name is taken, nor
  removed while anything names it. Writing is server-side apply as the governance plane, so an
  object already there gets back the type its row records, whoever changed it. It decides nothing,
  so it records nothing: each environment was decided when it was created (D-58).

  Each object is written while its row is share-locked and found not removed, so a removal made
  while the command runs is either waited for or seen, and an environment removed meanwhile is left
  out rather than brought back. An environment is refused, and nothing is written for it, when its
  name is longer than a namespace allows (`:name_too_long`, a name made before D-55) or its object
  is being deleted (`:being_removed`, D-58); a write that timed out is confirmed as `create/2`'s is.
  """
  @spec write_objects() :: [{String.t(), :ok | {:error, term()}}]
  def write_objects do
    for environment <- list_environments(),
        {:ok, {:written, result}} <- [Repo.transact(fn -> write_current(environment.id) end)],
        do: {environment.name, result}
  end

  defp write_current(id) do
    case lock_current(id, :share) do
      nil -> {:ok, :removed}
      environment -> {:ok, {:written, write_object(environment)}}
    end
  end

  defp write_object(%Environment{name: name} = environment) do
    if String.length(name) > Environment.max_name_length() do
      {:error, :name_too_long}
    else
      with :ok <- not_being_removed(name), do: written(environment)
    end
    |> plain()
  end

  # What the decisions' helpers return, without the details they give the audit record.
  defp plain({:error, :cluster_refused, details: %{"cluster" => message}}),
    do: {:error, {:cluster_refused, message}}

  defp plain(result), do: result

  @doc "A changeset for the form that creates an environment."
  @spec change_environment(map()) :: Ecto.Changeset.t()
  def change_environment(attrs \\ %{}),
    do: Environment.create_changeset(%Environment{}, attrs)

  @doc """
  Inserts an environment's row and nothing else: no decision is recorded and no object written.
  For tests' fixtures only; the console and the release command use `create/2`.
  """
  @spec create_environment(map()) :: {:ok, Environment.t()} | {:error, Ecto.Changeset.t()}
  def create_environment(attrs) do
    %Environment{}
    |> Environment.create_changeset(attrs)
    |> Repo.insert()
  end

  @doc """
  Every environment that is not removed, in the order of its name, for `scope`, who must hold one of
  D-82's platform capabilities anywhere, as the Environments page asks. A refusal is recorded as
  `environment.read`.
  """
  @spec list(Scope.t() | nil) :: {:ok, [Environment.t()]} | {:error, :forbidden}
  def list(scope) do
    with :ok <- may_read(scope, "environment.read"), do: {:ok, list_environments()}
  end

  @doc "The environment named `name`, not removed, for `scope`, as `list/1` lets them read it."
  @spec fetch(Scope.t() | nil, String.t()) ::
          {:ok, Environment.t()} | {:error, :forbidden | :not_found}
  def fetch(scope, name) when is_binary(name) do
    with :ok <- may_read(scope, "environment.read") do
      case visible_named(scope, name) do
        nil -> {:error, :not_found}
        environment -> {:ok, environment}
      end
    end
  end

  # D-110: a pipeline reads environments while it may make one of its application's, which its
  # first run does before any exists; which it may then see is visible_named/2's to say.
  defp reads_environments?(%Scope{deployment_identity: %{application_id: app}} = scope, _caps),
    do: Authority.allowed?(Scope.principal(scope), @deploy, {:application, app})

  defp reads_environments?(scope, capabilities),
    do: Authority.holds_any?(Scope.principal(scope), capabilities)

  @doc """
  The environment named `name`, not removed, as `scope` may name it: any for a person, and for a
  deployment identity only an ephemeral one of its application, so it learns no other's name
  (D-110). Nil otherwise. It decides no capability.
  """
  @spec visible_named(Scope.t() | nil, term()) :: Environment.t() | nil
  def visible_named(%Scope{deployment_identity: %{application_id: app} = identity}, name) do
    case get_environment_by_name(name) do
      %Environment{type: :ephemeral, application_id: ^app} = environment ->
        # D-121: a pull request's credential sees its own preview alone.
        if identity.reaches in [nil, environment.name], do: environment

      _other ->
        nil
    end
  end

  def visible_named(_scope, name) when is_binary(name), do: get_environment_by_name(name)
  def visible_named(_scope, _name), do: nil

  @doc """
  `:ok` when `scope` holds one of D-82's platform capabilities anywhere, which open the platform's
  environments and resources (`EhosWeb.Authorize`'s `:platform_capabilities`); otherwise the refusal
  is recorded as `action`, naming the capabilities, and `{:error, :forbidden}`.
  """
  @spec may_read(Scope.t() | nil, Audit.action()) :: :ok | {:error, :forbidden}
  def may_read(scope, action) do
    [first | others] = capabilities = Authority.platform_capabilities()

    if reads_environments?(scope, capabilities) do
      :ok
    else
      _ =
        Audit.refused(scope, action, :missing_capability,
          capability: first,
          details: %{"or" => others}
        )

      {:error, :forbidden}
    end
  end

  @doc """
  `:ok` when `scope` may create and remove environments, asked before an environment is looked up
  by a name the caller gave, so a caller who may not learns nothing of which names exist; otherwise
  the refusal is recorded as `action`, with what the caller gave as `details` (D-46), and
  `{:error, :forbidden}`. The decision asks again.
  """
  @spec may_manage(Scope.t() | nil, Audit.action(), map()) :: :ok | {:error, :forbidden}
  def may_manage(scope, action, details) do
    if manage?(scope) do
      :ok
    else
      _ = Audit.refused(scope, action, :forbidden, capability: @manage, details: given(details))
      {:error, :forbidden}
    end
  end

  @doc false
  # What a caller gave, as the record keeps it: each value cut as `Audit.given/1` cuts it.
  @spec given(map()) :: map()
  def given(details), do: Map.new(details, fn {key, value} -> {key, Audit.given(value)} end)

  @doc """
  Whether `environment` may hold anything of the application `application_id` (D-98): any that
  is not an ephemeral environment of another application. A binding for the whole application
  reaches every environment (`Ehos.Authority.contains?/2`), so whatever lists environments in one
  application's name asks this too (#647).
  """
  @spec of_application?(Environment.t(), Ecto.UUID.t()) :: boolean()
  def of_application?(%Environment{application_id: owner}, application_id),
    do: owner in [nil, application_id]

  @doc "Lists every environment that is not removed, in the order of its name."
  @spec list_environments() :: [Environment.t()]
  def list_environments do
    Repo.all(from e in current(), order_by: e.name)
  end

  @doc "`list_environments/0`, each with the application that owns it when it is ephemeral (D-98)."
  @spec list_environments_with_applications() :: [Environment.t()]
  def list_environments_with_applications,
    do: Repo.all(from e in current(), order_by: e.name, preload: :application)

  @doc """
  `environments`, one or a list, with the application that owns each ephemeral one (D-98) and the
  template each was made from, as a page or the API shows them.
  """
  @spec with_application_and_template(Environment.t()) :: Environment.t()
  @spec with_application_and_template([Environment.t()]) :: [Environment.t()]
  def with_application_and_template(%Environment{} = environment) do
    # Matched, so the result is an environment and not the list Repo.preload/2 also returns.
    %Environment{} = Repo.preload(environment, [:application, :template])
  end

  def with_application_and_template([]), do: []

  def with_application_and_template([_ | _] = environments) do
    [_ | _] = Repo.preload(environments, [:application, :template])
  end

  @doc """
  Gets the environment with this id, or nil, also when the id is not a UUID or the environment is
  removed.
  """
  @spec get_environment(String.t()) :: Environment.t() | nil
  def get_environment(id) when is_binary(id) do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> Repo.get(current(), id)
      :error -> nil
    end
  end

  @doc """
  The ids among `ids` of environments that are not removed. It asks nothing of who calls it, so a
  caller passes only ids of environments the person was already shown.
  """
  @spec current_ids([Ecto.UUID.t()]) :: MapSet.t(Ecto.UUID.t())
  def current_ids([]), do: MapSet.new()

  def current_ids(ids) when is_list(ids),
    do: MapSet.new(Repo.all(from e in current(), where: e.id in ^ids, select: e.id))

  @doc "Gets the environment with this name, or nil when there is none or it is removed."
  @spec get_environment_by_name(String.t()) :: Environment.t() | nil
  def get_environment_by_name(name) when is_binary(name) do
    Repo.get_by(current(), name: name)
  end
end
