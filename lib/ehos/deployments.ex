defmodule Ehos.Deployments do
  @moduledoc """
  Deploying an application's image, with its manifest, to an environment (D-52, D-53, D-54, D-55).

  `preview/3` is the check before a person confirms a deployment: what the manifest's authority
  adds or takes away in that environment, which of its needs binds to what, and why the
  deployment would be refused. It decides nothing, so it changes nothing, and a preview allowed is
  not recorded; one refused for want of `ehos.application.deploy` is (D-46).

  `deploy/4` is the decision: in one transaction it keeps the manifest as a version, puts it in
  force, binds each need and records the deployment `pending` with both digests; or it refuses and
  records why, and nothing reaches the cluster (FM-28). Once it has committed, the `EhosApplication`
  and `EhosDeployment` objects the operator realises are written, and the deployment is
  `activating`, or `failed` with the cluster's answer.
  """

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.{Application, EhosYaml, Manifest, ManifestVersion}
  alias Ehos.Audit
  alias Ehos.Audit.Event
  alias Ehos.Authority
  alias Ehos.Credentials
  alias Ehos.Deployments.{Cluster, Deployment}
  alias Ehos.Environments
  alias Ehos.Environments.Environment
  alias Ehos.Repo
  alias Ehos.Resources

  import Ecto.Query, only: [from: 2]

  @deploy "ehos.application.deploy"
  @register "ehos.application.register"

  # A host name, which a public entry's address is, has at most 253 characters, and a label of it,
  # which an entry's name is, 63 (RFC 1035).
  @max_host_length 253
  @max_label_length 63

  @typedoc """
  A need of the manifest, what it asks for, and what the environment binds it to, or why it
  cannot.
  """
  @type need :: %{
          need: String.t(),
          asks: EhosYaml.Database.t(),
          binding: {:bound, String.t()} | {:refused, String.t()}
        }

  @typedoc """
  What deploying a manifest to an environment would do:

  - `application`, the name the manifest gives, and `known`, whether EHOS has it already; a
    deployment of an unknown one creates it;
  - `digest` and `authority_digest`, the manifest's two digests (D-52);
  - `in_force`, the digest of the version in force in the environment, or nil: the version
    itself, its document and who submitted it, are for holders of `ehos.application.register`,
    which a deployer need not be. `authority` is `"unchanged"` when the version in force has the
    manifest's authority digest, `"changed"` otherwise, and when none is in force;
  - `diff`, what the authority adds and takes away there, as `Ehos.Applications.diff/2` says it;
  - `register`, whether the deployment also needs `ehos.application.register` there, because it
    changes the authority in force, and whether the person holds it (D-52);
  - `needs`, each need with its binding (D-54);
  - `refusals`, why the deployment would be refused, empty when it would not.
  """
  @type preview :: %{
          application: String.t(),
          known: boolean(),
          environment: Environment.t(),
          digest: String.t(),
          authority_digest: String.t(),
          in_force: String.t() | nil,
          authority: String.t(),
          diff: map(),
          register: %{needed: boolean(), held: boolean()},
          needs: [need()],
          refusals: [String.t()]
        }

  @doc """
  What deploying `document`, an application manifest, to `environment` would do, for someone who
  holds `ehos.application.deploy` there: for the application in that environment, or at the whole
  platform for an application EHOS does not know yet.

  Someone who holds it nowhere that could reach the environment is refused before the document is
  read, as a submission is (D-50). A document EHOS refuses gives its reasons, as a submission
  would. Only an `ehos.manifest/v2` can be deployed: a v1 says nothing about the workload.
  """
  @spec preview(Scope.t() | nil, Environment.t(), binary()) ::
          {:ok, preview()} | {:error, :forbidden} | {:error, [String.t()]}
  def preview(scope, %Environment{} = environment, document) when is_binary(document) do
    with :ok <- deploys_there(scope, environment, "deployment.preview"),
         {:ok, parsed} <- deployable(Manifest.parse(document)) do
      application = Applications.get_application_by_name(parsed.manifest.application)
      at = authority_scope(application, environment)

      if Authority.allowed?(principal(scope), @deploy, at) do
        {:ok, build(scope, environment, application, parsed, at)}
      else
        refuse(scope, environment, parsed, at)
      end
    end
  end

  defp deploys_there(scope, environment, action) do
    held = Authority.scopes(principal(scope), @deploy)

    if Enum.any?(held, &reaches?(&1, environment)) do
      :ok
    else
      _ =
        Audit.refused(scope, action, :forbidden,
          capability: @deploy,
          details: %{"environment" => environment.name}
        )

      {:error, :forbidden}
    end
  end

  # A binding at the whole platform, to an application, or to an application in this environment.
  defp reaches?(:platform, _environment), do: true
  defp reaches?({:application, _application_id}, _environment), do: true
  defp reaches?({:application, _application_id, id}, %Environment{id: id}), do: true
  defp reaches?(_scope, _environment), do: false

  defp deployable({:ok, %{manifest: %Manifest{}}}) do
    {:error,
     [
       "a deployment needs an ehos.manifest/v2: an ehos.manifest/v1 says nothing about the " <>
         "workload, what it needs, serves or is probed on"
     ]}
  end

  defp deployable(parsed), do: parsed

  defp authority_scope(nil, _environment), do: :platform

  defp authority_scope(%Application{id: id}, %Environment{id: environment_id}),
    do: {:application, id, environment_id}

  defp refuse(scope, environment, parsed, at) do
    details = %{
      "application" => parsed.manifest.application,
      "environment" => environment.name,
      "digest" => parsed.digest
    }

    _ =
      Audit.refused(scope, "deployment.preview", :forbidden,
        capability: @deploy,
        scope: at,
        details: details
      )

    {:error, :forbidden}
  end

  defp build(scope, environment, application, parsed, at) do
    in_force = application && Applications.version_in_force(application, environment)
    authority = Applications.authority_change(in_force, parsed.authority_digest)
    register_needed = authority == "changed"
    register_held = Authority.allowed?(principal(scope), @register, at)
    name = parsed.manifest.application
    runtime = parsed.manifest.runtime
    needs = needs(environment, name, runtime)

    # What the decision would refuse the names or the data for, said as its record says it.
    about = %{"application" => name, "environment" => environment.name}

    naming =
      for {reason, details} <-
            naming(environment, name, runtime) ++ kept(environment, application, runtime),
          do: sentence(reason, details, about)

    %{
      application: parsed.manifest.application,
      known: application != nil,
      environment: environment,
      digest: parsed.digest,
      authority_digest: parsed.authority_digest,
      in_force: in_force && in_force.digest,
      authority: authority,
      diff: Applications.diff(in_force && ManifestVersion.authority(in_force), parsed.authority),
      register: %{needed: register_needed, held: register_held},
      needs: Enum.map(needs, &Map.delete(&1, :resolved)),
      refusals:
        for(%{need: need, binding: {:refused, reason}} <- needs, do: "needs.#{need}: #{reason}") ++
          naming ++
          if(register_needed and not register_held,
            do: [
              "it puts another authority in force in #{environment.name}, which also needs " <>
                "#{@register} there"
            ],
            else: []
          )
    }
  end

  defp needs(environment, application, %EhosYaml{database: database}) do
    for {need, asks} <- [{"database", database}], asks != nil do
      resolved = Resources.resolve(environment, application, asks.engine, asks.version)
      %{need: need, asks: asks, resolved: resolved, binding: bind(environment, asks, resolved)}
    end
  end

  # D-54: a need is bound to a resource of its kind in the register, the one the application is
  # bound to in the environment or else the environment's default, and a deployment whose need
  # cannot be bound is refused before anything is written to the cluster (FM-28).
  defp bind(%Environment{name: name} = environment, %EhosYaml.Database{} = asks, resolved) do
    case resolved do
      {:ok, resource, schema} ->
        {:bound, "#{resource.name}, PostgreSQL #{resource.version}, schema #{schema}"}

      {:error, :unbound} ->
        {:refused, "#{name} has no resource bound for a #{asks.engine} database"}

      {:error, {:version, resource}} ->
        {:refused,
         "#{resource.name}, bound in #{name}, runs PostgreSQL #{resource.version}, and the " <>
           "manifest asks for #{asks.version}"}

      {:error, {:across_the_line, resource}} ->
        {:refused,
         "#{resource.name}, bound in #{name}, does not serve #{Resources.serves(environment)} " <>
           "environments"}

      {:error, {:schema_taken, schema}} ->
        {:refused, "the schema #{schema} is another binding's"}

      {:error, {:schema_reserved, schema}} ->
        {:refused, "the schema #{schema} is a name PostgreSQL reserves"}

      {:error, {:schema_too_long, schema}} ->
        {:refused,
         "the schema #{schema} is longer than #{Resources.max_schema_length()} characters"}

      # D-63: its first binding anywhere, checked against every environment.
      {:error, {:schema_too_long_elsewhere, schemas}} ->
        {:refused,
         "its schema would be longer than #{Resources.max_schema_length()} characters in " <>
           "another environment: #{Enum.join(schemas, ", ")}"}
    end
  end

  @typedoc "Why a deployment was refused; each is recorded, with what it was about."
  @type refusal ::
          :forbidden
          | :not_found
          | :invalid_image
          | [String.t()]
          | :unbound
          | :name_taken
          | :name_too_long
          | :host_too_long
          | :object_taken
          | :database_kept
          | :schema_taken
          | :binding_moved
          | :changed
          | Ecto.Changeset.t()

  @summaries %{
    unbound: "the environment cannot bind what the manifest needs; its preview says why",
    database_kept: "the application used a database in the environment, which stays bound",
    name_taken: "an entry is named as another application's entry in the environment",
    name_too_long: "an entry's name, <application>-<entry>, would be longer than 63 characters",
    host_too_long: "a public entry's address would be longer than 253 characters",
    object_taken: "the deployment's object, <application>-<environment>, is another's",
    schema_taken: "the schema the application would get is another binding's",
    binding_moved: "the application's binding moved while the deployment was decided",
    changed: "the version in force changed after the preview",
    forbidden: "the deployment needs a capability the deployer does not hold there",
    not_found: "the environment was removed",
    invalid_image: "the image is not named by digest"
  }

  @doc """
  What a refusal of `deploy/5` says without its details, for the API and the console; the
  preview and the audit record say it with them.
  """
  @spec summary(refusal()) :: String.t()
  def summary(reason) when is_map_key(@summaries, reason), do: @summaries[reason]
  def summary(reasons) when is_list(reasons), do: "the manifest is refused"
  def summary(%Ecto.Changeset{}), do: "the deployment could not be recorded"
  def summary(reason), do: "the deployment was refused (#{inspect(reason)})"

  @doc """
  Deploys `image`, pinned by digest, with `document`, an `ehos.manifest/v2`, to `environment`, as
  a decision of `scope` (D-52, D-53).

  Refused, and recorded, without reading the document when the person holds
  `ehos.application.deploy` nowhere that reaches the environment (D-50), and without a decision
  when the image is not pinned by digest or the document is not a valid v2. Otherwise the decision,
  in one transaction, which deployments to the environment take one after another, and which holds
  the environment against its removal (D-58):

    1. `ehos.application.deploy` for the application there, or at the whole platform for one EHOS
       does not know yet; and `ehos.application.register` too when the manifest's authority digest
       is not the one in force (D-52);
    2. each need bound as `preview/3` says, or the deployment refused with why (FM-28), and no
       database left behind once the application has used one there (D-54);
    3. its entries' names, the name of its object and its hosts each its own and within their
       bounds (D-55): `ledger`'s `api` and `ledger-api`'s `web` are both `ledger-api`, and `a-b` in
       `c` and `a` in `b-c` share the object `a-b-c`;
    4. the manifest kept as a version, and put in force;
    5. the application's own binding made, or the one it has marked used, so its data does not
       move (D-54);
    6. the deployment recorded `pending`, with the image's digest and both of the manifest's.

  A refusal is recorded, and nothing reaches the cluster. Once the decision has committed, the
  `EhosApplication` and the `EhosDeployment` are written, a write that timed out confirmed by
  reading it back, and the deployment is `activating`: `{:ok, deployment}`. When the cluster does
  not take them, it is `failed`, with the cluster's answer: `{:error, {:cluster_refused,
  deployment}}`. When a later deployment of the application there was decided first, it is
  `superseded`, and its objects are not written: `{:error, {:superseded, deployment}}`. The writes
  hold the object's lock, and no row: deployments of other objects go on meanwhile. The version
  stays in force, as an activation's does.

  With `in_force:`, the digest of the version in force there that a preview showed, or nil for
  none, the decision is refused as `:changed`, and recorded, when another is in force by then: what
  is deployed is what the person confirmed, as an activation's `replacing:` makes it.
  """
  @spec deploy(Scope.t() | nil, Environment.t(), String.t(), binary(), keyword()) ::
          {:ok, Deployment.t()}
          | {:error, refusal()}
          | {:error, {:cluster_refused | :superseded, Deployment.t()}}
  def deploy(scope, %Environment{} = environment, image, document, opts \\ [])
      when is_binary(image) and is_binary(document) and is_list(opts) do
    about = %{"environment" => environment.name}

    with :ok <- deploys_there(scope, environment, "deployment.deploy"),
         :ok <- pinned(scope, image, about),
         {:ok, parsed} <- deploying(scope, document, about) do
      details =
        Map.merge(about, %{
          "application" => parsed.manifest.application,
          "digest" => parsed.digest,
          "image" => image
        })

      decided =
        Audit.decide(scope, "deployment.deploy", [capability: @deploy, details: details], fn ->
          decided(scope, environment, image, parsed, opts)
        end)

      with {:ok, {deployment, objects}} <- decided, do: realised(deployment, objects)
    end
  end

  defp pinned(scope, image, about) do
    if Ehos.Cluster.pinned?(image) do
      :ok
    else
      details = Map.put(about, "image", Audit.given(image))

      _ =
        Audit.refused(scope, "deployment.deploy", :invalid_image,
          capability: @deploy,
          details: details
        )

      {:error, :invalid_image}
    end
  end

  # Parsed before the decision's transaction opens, as a submission is: a large document takes a
  # while to validate, and must not hold a connection meanwhile.
  defp deploying(scope, document, about) do
    case deployable(Manifest.parse(document)) do
      {:ok, parsed} ->
        {:ok, parsed}

      {:error, reasons} ->
        _ =
          Audit.refused(scope, "deployment.deploy", reasons, capability: @deploy, details: about)

        {:error, reasons}
    end
  end

  defp decided(scope, environment, image, parsed, opts) do
    name = parsed.manifest.application
    runtime = parsed.manifest.runtime

    with {:ok, environment} <- held(environment, Cluster.name(name, environment.name)),
         known = Applications.lock_application({:name, name}),
         at = authority_scope(known, environment),
         :ok <- allowed(scope, @deploy, at),
         :ok <- as_previewed(known, environment, opts),
         :ok <- authority_allowed(scope, known, environment, parsed, at),
         {:ok, bound} <- bound(environment, name, runtime),
         :ok <- first_refusal(naming(environment, name, runtime)),
         :ok <- first_refusal(kept(environment, known, runtime)) do
      version = Applications.record_version(scope, parsed)
      application = version.application

      with :ok <- created_as_previewed(known, application, environment, opts),
           {:ok, activation} <- Applications.put_version_in_force(scope, version, environment),
           {:ok, data} <- claimed(environment, application, bound) do
        names = entry_names(name, runtime)
        deployment = recorded(scope, application, environment, version, image, names)

        objects = %{
          application: name,
          environment: environment.name,
          image: image,
          runtime: runtime,
          data: data
        }

        {:ok, {deployment, objects},
         scope: {:application, application.id, environment.id},
         details: %{
           "deployment_id" => deployment.id,
           "activation" => activation,
           "data" => data && %{"resource" => data.resource, "schema" => data.schema}
         }}
      end
    end
  end

  # An arbitrary key for PostgreSQL's advisory locks, "EHDP" in ASCII, with the environment's.
  @deploy_lock 0x45484450

  # Deployments to an environment follow one another, and so do those making one object, whose
  # name another pair's may be: what makes a name or a binding free cannot change between the check
  # and the write. The environment's lock is always taken first. They share the environment's row,
  # as an activation and a binding do, so a removal waits for them or is seen by them (D-58). The
  # application's row is taken after it, and an activation takes the two the other way round: they
  # do not deadlock only because both share the environment's row, which shares do not wait for.
  # Neither may take it FOR UPDATE.
  defp held(environment, object) do
    _locked = locked(environment.id)
    _locked = locked(object)

    case Environments.lock_current(environment.id, :share) do
      nil -> {:error, :not_found}
      environment -> {:ok, environment}
    end
  end

  defp locked(key),
    do: Repo.query!("SELECT pg_advisory_xact_lock($1, hashtext($2))", [@deploy_lock, key])

  defp allowed(scope, capability, at) do
    if Authority.allowed?(principal(scope), capability, at),
      do: :ok,
      else: {:error, :forbidden, scope: at, details: %{"needs" => capability}}
  end

  # D-52: a deployment that puts another authority in force needs what an activation needs.
  defp authority_allowed(scope, application, environment, parsed, at) do
    in_force = application && Applications.version_in_force(application, environment)

    case Applications.authority_change(in_force, parsed.authority_digest) do
      "unchanged" -> :ok
      "changed" -> allowed(scope, @register, at)
    end
  end

  # An application EHOS did not know had no row to lock: one submitted and activated meanwhile is
  # waited for by its creation, and its row is locked once there is one.
  defp created_as_previewed(nil, application, environment, opts) do
    application.id |> Applications.lock_application() |> as_previewed(environment, opts)
  end

  defp created_as_previewed(_known, _application, _environment, _opts), do: :ok

  defp as_previewed(application, environment, opts) do
    with {:ok, shown} <- Keyword.fetch(opts, :in_force),
         in_force = application && Applications.version_in_force(application, environment),
         now when now != shown <- in_force && in_force.digest do
      {:error, :changed, details: %{"previewed" => shown, "in_force" => now}}
    else
      _same_or_unasked -> :ok
    end
  end

  # FM-28: a need the environment cannot bind refuses the deployment before anything is written.
  defp bound(environment, application, runtime) do
    needs = needs(environment, application, runtime)

    case for(%{need: need, binding: {:refused, why}} <- needs, do: "needs.#{need}: #{why}") do
      [] ->
        {:ok,
         for(
           %{asks: asks, resolved: {:ok, resource, schema}} <- needs,
           do: {asks.engine, resource, schema}
         )}

      reasons ->
        {:error, :unbound, details: %{"needs" => reasons}}
    end
  end

  defp first_refusal([]), do: :ok

  defp first_refusal([{reason, details} | _rest]),
    do: {:error, reason, details: details}

  defp entry_names(application, runtime),
    do: Enum.map(runtime.serves, &Ehos.Cluster.entry_name(application, &1.name))

  # D-55: what the deployment's objects are called is its own, and within the bounds of the names
  # it becomes: an entry's name is a DNS label, and a public one's host a host name. Each is a
  # refusal and its details, which sentence/3 says.
  defp naming(environment, application, runtime) do
    names = entry_names(application, runtime)
    domain = URI.parse(Credentials.issuer()).host

    too_long =
      for name <- names, String.length(name) > @max_label_length do
        {:name_too_long, %{"name" => name}}
      end

    hosts =
      for serve <- runtime.serves,
          serve.public,
          host = host(application, serve.name, environment, domain),
          String.length(host) > @max_host_length do
        {:host_too_long, %{"host" => host}}
      end

    too_long ++
      hosts ++ taken(environment, application, names) ++ object(environment, application)
  end

  # Another application's latest deployment there that did not fail holds its names: one that
  # failed left the objects of the one before it, which still has them.
  defp taken(_environment, _application, []), do: []

  defp taken(environment, application, names) do
    latest =
      from d in Deployment,
        join: a in assoc(d, :application),
        where:
          d.environment_id == ^environment.id and a.name != ^application and d.state != :failed,
        distinct: d.application_id,
        order_by: [asc: d.application_id, desc: d.inserted_at],
        select: %{application: a.name, names: d.names}

    for %{names: theirs, application: other} <- Repo.all(latest),
        shared = Enum.filter(names, &(&1 in theirs)),
        shared != [] do
      {:name_taken, %{"names" => shared, "held_by" => other}}
    end
  end

  # The object is `<application>-<environment>`, which another pair may make too: one whose
  # deployment did not fail, in an environment not removed.
  defp object(environment, application) do
    name = Cluster.name(application, environment.name)

    held_by =
      Repo.all(
        from d in Deployment,
          join: a in assoc(d, :application),
          join: e in assoc(d, :environment),
          where:
            d.object == ^name and d.state != :failed and is_nil(e.removed_at) and
              (a.name != ^application or e.name != ^environment.name),
          distinct: true,
          select: {a.name, e.name}
      )

    for {other, elsewhere} <- held_by do
      {:object_taken, %{"object" => name, "held_by" => other, "held_in" => elsewhere}}
    end
  end

  # D-54: a database, once used there, stays bound: the deployment's object keeps its data, which
  # a manifest that needs none would have it drop.
  defp kept(_environment, nil, _runtime), do: []
  defp kept(_environment, _application, %EhosYaml{database: %EhosYaml.Database{}}), do: []

  defp kept(environment, application, _runtime) do
    if Resources.used?(environment, application, "postgres"),
      do: [{:database_kept, %{"need" => "database"}}],
      else: []
  end

  defp claimed(_environment, _application, []), do: {:ok, nil}

  defp claimed(environment, application, [{kind, resource, schema}]) do
    case Resources.claim(environment, application, kind, resource, schema) do
      {:ok, _binding} -> {:ok, %{resource: resource.name, schema: schema}}
      {:error, {:schema_taken, schema}} -> {:error, :schema_taken, details: %{"schema" => schema}}
      {:error, :moved} -> {:error, :binding_moved}
      {:error, %Ecto.Changeset{} = changeset} -> {:error, changeset}
    end
  end

  defp recorded(scope, application, environment, version, image, names) do
    [_repository, digest] = String.split(image, "@", parts: 2)

    Repo.insert!(%Deployment{
      application_id: application.id,
      environment_id: environment.id,
      manifest_version_id: version.id,
      image: image,
      image_digest: digest,
      manifest_digest: version.digest,
      authority_digest: version.authority_digest,
      names: names,
      object: Cluster.name(application.name, environment.name),
      state: :pending,
      deployed_by_id: scope.person.id
    })
  end

  # After the decision: the objects, then the state they leave the deployment in, under the
  # object's lock, so a deployment's objects are never written after a later one's. One a later
  # deployment was decided before is superseded, and its objects not written. The cluster's answer
  # is kept as the failure, as the operator's status will be (D-55). A deployment whose writer dies
  # before this stays pending: step 7 finds it.
  defp realised(deployment, objects) do
    {:ok, result} =
      Repo.transact(fn ->
        _locked = locked(deployment.object)

        if later?(deployment) do
          {:ok, {:error, {:superseded, moved(deployment, :superseded, nil)}}}
        else
          {:ok, written_and_moved(deployment, objects)}
        end
      end)

    result
  end

  defp later?(%Deployment{} = deployment) do
    Repo.exists?(
      from d in Deployment,
        where:
          d.application_id == ^deployment.application_id and
            d.environment_id == ^deployment.environment_id and
            d.inserted_at > ^deployment.inserted_at
    )
  end

  defp written_and_moved(deployment, objects) do
    case written(objects) do
      :ok ->
        {:ok, moved(deployment, :activating, nil)}

      {:error, reason} ->
        {:error, {:cluster_refused, moved(deployment, :failed, Ehos.Cluster.describe(reason))}}
    end
  end

  # The column holds 1024 code points, as PostgreSQL counts them, and no NUL.
  @max_failure_length 1024

  defp moved(deployment, state, failure) do
    deployment
    |> Ecto.Changeset.change(state: state, failure: failure && storable(failure))
    |> Repo.update!()
  end

  defp storable(text) do
    text = if String.valid?(text), do: text, else: inspect(text)

    text
    |> String.replace(<<0>>, "\uFFFD")
    |> String.codepoints()
    |> Enum.take(@max_failure_length)
    |> Enum.join()
  end

  # A write that timed out may have been made all the same: the object says whether it was.
  defp written(objects) do
    name = Cluster.name(objects.application, objects.environment)

    with :ok <- Cluster.impl().apply_application(objects.application) do
      objects |> Cluster.impl().apply_deployment() |> confirmed(name, objects)
    end
  end

  defp confirmed({:error, :timeout} = timeout, name, objects) do
    if Cluster.impl().deployment_spec(name) == {:ok, Cluster.spec(objects)},
      do: :ok,
      else: timeout
  end

  defp confirmed(result, _name, _objects), do: result

  # What a refusal says, from its reason, its details and what it was about: the application's
  # name and the environment's. The preview says it so, and an application's page from the record,
  # whose details are what this module put there; anything else is said by its reason alone.
  defp sentence(:forbidden, %{"needs" => capability}, %{"environment" => environment})
       when is_binary(capability),
       do: "it needs #{capability} in #{environment}"

  defp sentence(:unbound, %{"needs" => [_ | _] = reasons}, _about), do: Enum.join(reasons, "; ")

  defp sentence(:name_too_long, %{"name" => name}, _about),
    do: "the entry's name #{name} is longer than #{@max_label_length} characters"

  defp sentence(:host_too_long, %{"host" => host}, _about),
    do: "the address #{host} is longer than #{@max_host_length} characters"

  defp sentence(:name_taken, %{"names" => [_ | _] = names, "held_by" => other}, about),
    do: "#{Enum.join(names, ", ")} is #{other}'s in #{about["environment"]}"

  defp sentence(:object_taken, %{"object" => name, "held_by" => other, "held_in" => there}, _),
    do: "the object #{name} is #{other}'s in #{there}"

  defp sentence(:database_kept, _details, about),
    do: "#{about["application"]} used a database in #{about["environment"]}, which stays bound"

  defp sentence(:schema_taken, %{"schema" => schema}, _about),
    do: "the schema #{schema} is another binding's"

  defp sentence(:binding_moved, _details, _about),
    do: "the application's binding moved while the deployment was decided"

  defp sentence(:changed, _details, about),
    do: "the version in force in #{about["environment"]} changed after the preview"

  defp sentence(:not_found, _details, about), do: "#{about["environment"]} was removed meanwhile"
  defp sentence(reason, _details, _about), do: "refused: #{reason}"

  ## Reading

  # The reasons the decision records, as sentence/3 knows them; the record keeps them as text.
  @recorded ~w(forbidden unbound name_too_long host_too_long name_taken object_taken
               database_kept schema_taken binding_moved changed not_found)a
            |> Map.new(&{Atom.to_string(&1), &1})

  # A deployment the cluster has, or is being given: the latest of these is the one in force. One
  # that failed left the objects of the one before it, and one superseded was never written.
  @in_force_states [:pending, :activating, :active]

  # How many deployments, and how many refusals, an application's page shows in an environment.
  @history_limit 50

  @doc """
  The environments `scope` may deploy to, in the order of their names: those its
  `ehos.application.deploy` reaches. Whether it may deploy a manifest's application there is for
  `preview/3` to say, once the manifest names it.
  """
  @spec environments(Scope.t() | nil) :: [Environment.t()]
  def environments(scope) do
    held = Authority.scopes(principal(scope), @deploy)

    for environment <- Environments.list_environments(),
        Enum.any?(held, &reaches?(&1, environment)),
        do: environment
  end

  @doc """
  The environments where `scope` may see the application's deployments, in the order of their
  names: those where it holds `ehos.application.deploy` or `ehos.application.register` for the
  application.
  """
  @spec visible_environments(Scope.t() | nil, Application.t()) :: [Environment.t()]
  def visible_environments(scope, %Application{id: id}) do
    held = held(scope)

    for environment <- Environments.list_environments(),
        Enum.any?(held, &Authority.contains?(&1, {:application, id, environment.id})),
        do: environment
  end

  defp held(scope),
    do: Enum.flat_map([@deploy, @register], &Authority.scopes(principal(scope), &1))

  @typedoc """
  A deployment as an application's page lists it, with who decided it, or a deployment refused,
  from the audit record (FM-21), with who asked for it and why it was refused.
  """
  @type past ::
          %{kind: :deployment, at: DateTime.t(), deployment: Deployment.t(), by: String.t() | nil}
          | %{
              kind: :refused,
              at: DateTime.t(),
              id: Ecto.UUID.t(),
              image: String.t() | nil,
              digest: String.t() | nil,
              by: String.t() | nil,
              why: String.t()
            }

  @typedoc """
  An application's deployments in an environment: the one in force, the addresses of its public
  entries, and the deployments and refusals before it, newest first.
  """
  @type history :: %{in_force: past() | nil, addresses: [String.t()], before: [past()]}

  @doc """
  The application's deployments in `environment`, for someone who holds `ehos.application.deploy`
  or `ehos.application.register` for it there: the latest that the cluster has or is being given,
  which is in force, and the addresses of its public entries (D-55); then the other deployments
  and the deployments refused, newest first, at most 50 of each. A refusal is listed when the
  decision refused it, which is once the manifest named the application.
  """
  @spec history(Scope.t() | nil, Application.t(), Environment.t()) ::
          {:ok, history()} | {:error, :forbidden}
  def history(scope, %Application{} = application, %Environment{} = environment) do
    at = {:application, application.id, environment.id}

    if Enum.any?(held(scope), &Authority.contains?(&1, at)) do
      {:ok, read_history(application, environment)}
    else
      {:error, :forbidden}
    end
  end

  defp read_history(application, environment) do
    ours = from d in Deployment, where: d.application_id == ^application.id

    ours =
      from d in ours,
        where: d.environment_id == ^environment.id,
        order_by: [desc: d.inserted_at, desc: d.id]

    in_force =
      Repo.one(
        from d in ours,
          where: d.state in ^@in_force_states,
          limit: 1,
          preload: :manifest_version
      )

    deployments =
      Repo.all(
        from d in ours,
          where: d.id != ^((in_force && in_force.id) || Ecto.UUID.generate()),
          limit: ^@history_limit
      )

    refused = refused(application, environment)

    labels =
      [in_force | deployments]
      |> Enum.reject(&is_nil/1)
      |> Enum.map(& &1.deployed_by_id)
      |> Enum.concat(for event <- refused, event.actor_id, do: event.actor_id)
      |> Accounts.principal_labels()

    about = %{"application" => application.name, "environment" => environment.name}

    before =
      Enum.map(deployments, &listed(&1, labels)) ++
        Enum.map(refused, &listed_refusal(&1, labels, about))

    %{
      in_force: in_force && listed(in_force, labels),
      addresses: addresses(in_force, application, environment),
      before: Enum.sort_by(before, & &1.at, {:desc, DateTime})
    }
  end

  # D-39: what the decision refused once it knew the application. An environment of the same name
  # removed before this one was created is not this one.
  defp refused(application, environment) do
    Repo.all(
      from e in Event,
        where:
          e.action == "deployment.deploy" and e.outcome == :refused and
            fragment("(?->>'application')", e.details) == ^application.name and
            fragment("(?->>'environment')", e.details) == ^environment.name and
            e.occurred_at >= ^environment.inserted_at,
        order_by: [desc: e.occurred_at, desc: e.id],
        limit: ^@history_limit
    )
  end

  defp listed(deployment, labels),
    do: %{
      kind: :deployment,
      at: deployment.inserted_at,
      deployment: deployment,
      by: label(labels, deployment.deployed_by_id)
    }

  defp listed_refusal(event, labels, about) do
    why =
      case Map.fetch(@recorded, event.reason) do
        {:ok, reason} -> sentence(reason, event.details, about)
        :error -> "refused: #{event.reason}"
      end

    %{
      kind: :refused,
      at: event.occurred_at,
      id: event.id,
      image: text(event.details["image"]),
      digest: text(event.details["digest"]),
      by: label(labels, event.actor_id),
      why: why
    }
  end

  defp text(value) when is_binary(value), do: value
  defp text(_value), do: nil

  defp label(labels, id) do
    case Map.fetch(labels, id) do
      {:ok, %{label: label}} -> label
      :error -> nil
    end
  end

  # D-55: a public entry is served at `<entry's name>.<environment>.<domain>`.
  defp addresses(nil, _application, _environment), do: []

  defp addresses(%Deployment{manifest_version: version}, application, environment) do
    domain = URI.parse(Credentials.issuer()).host

    for %{"name" => name, "public" => true} <- ManifestVersion.document(version)["serves"] || [],
        do: "https://" <> host(application.name, name, environment, domain)
  end

  # D-55: as the operator's Ingress names it, from the domain the chart sets for both.
  defp host(application, entry, environment, domain),
    do: "#{Ehos.Cluster.entry_name(application, entry)}.#{environment.name}.#{domain}"

  @doc """
  What is deployed in `environment`, as `scope` may see it: each application whose deployments
  there it may see (`history/3`), with the deployment in force, in the order of the applications'
  names. Applications it may not see are left out, so it does not learn they are there.
  """
  @spec deployed(Scope.t() | nil, Environment.t()) :: [
          %{application: Application.t(), deployment: Deployment.t()}
        ]
  def deployed(scope, %Environment{id: environment_id}) do
    case held(scope) do
      [] ->
        []

      held ->
        Repo.all(
          from d in Deployment,
            join: a in assoc(d, :application),
            where: d.environment_id == ^environment_id and d.state in ^@in_force_states,
            distinct: d.application_id,
            order_by: [asc: d.application_id, desc: d.inserted_at, desc: d.id],
            preload: [application: a]
        )
        |> Enum.filter(fn deployment ->
          Enum.any?(
            held,
            &Authority.contains?(&1, {:application, deployment.application_id, environment_id})
          )
        end)
        |> Enum.map(&%{application: &1.application, deployment: &1})
        |> Enum.sort_by(& &1.application.name)
    end
  end

  defp principal(scope), do: scope && scope.person
end
