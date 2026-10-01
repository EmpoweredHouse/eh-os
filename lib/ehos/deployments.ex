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

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.{Application, EhosYaml, Manifest, ManifestVersion}
  alias Ehos.Audit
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

    # What the decision would refuse the names or the data for, said as it would say it.
    naming =
      for {_reason, _details, sentence} <-
            naming(environment, name, runtime) ++ kept(environment, application, runtime),
          do: sentence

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
          | Ecto.Changeset.t()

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
  """
  @spec deploy(Scope.t() | nil, Environment.t(), String.t(), binary()) ::
          {:ok, Deployment.t()}
          | {:error, refusal()}
          | {:error, {:cluster_refused | :superseded, Deployment.t()}}
  def deploy(scope, %Environment{} = environment, image, document)
      when is_binary(image) and is_binary(document) do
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
          decided(scope, environment, image, parsed)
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

  defp decided(scope, environment, image, parsed) do
    name = parsed.manifest.application
    runtime = parsed.manifest.runtime

    with {:ok, environment} <- held(environment, Cluster.name(name, environment.name)),
         application = Applications.get_application_by_name(name),
         at = authority_scope(application, environment),
         :ok <- allowed(scope, @deploy, at),
         :ok <- authority_allowed(scope, application, environment, parsed, at),
         {:ok, bound} <- bound(environment, name, runtime),
         :ok <- first_refusal(naming(environment, name, runtime)),
         :ok <- first_refusal(kept(environment, application, runtime)) do
      version = Applications.record_version(scope, parsed)
      application = version.application

      with {:ok, activation} <- Applications.put_version_in_force(scope, version, environment),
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
  # as an activation and a binding do, so a removal waits for them or is seen by them (D-58), and
  # none deadlocks with an activation, which takes the application's row before the environment's.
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

  defp first_refusal([{reason, details, _sentence} | _rest]),
    do: {:error, reason, details: details}

  defp entry_names(application, runtime),
    do: Enum.map(runtime.serves, &Ehos.Cluster.entry_name(application, &1.name))

  # D-55: what the deployment's objects are called is its own, and within the bounds of the names
  # it becomes: an entry's name is a DNS label, and a public one's host a host name. Each is a
  # refusal, its details and the sentence a preview says it with.
  defp naming(environment, application, runtime) do
    names = entry_names(application, runtime)
    domain = URI.parse(Credentials.issuer()).host

    too_long =
      for name <- names, String.length(name) > @max_label_length do
        {:name_too_long, %{"name" => name},
         "the entry's name #{name} is longer than #{@max_label_length} characters"}
      end

    hosts =
      for serve <- runtime.serves,
          serve.public,
          host =
            "#{Ehos.Cluster.entry_name(application, serve.name)}.#{environment.name}.#{domain}",
          String.length(host) > @max_host_length do
        {:host_too_long, %{"host" => host},
         "the address #{host} is longer than #{@max_host_length} characters"}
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
      {:name_taken, %{"names" => shared, "application" => other},
       "#{Enum.join(shared, ", ")} is #{other}'s in #{environment.name}"}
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
      {:object_taken, %{"object" => name, "application" => other, "environment" => elsewhere},
       "the object #{name} is #{other}'s in #{elsewhere}"}
    end
  end

  # D-54: a database, once used there, stays bound: the deployment's object keeps its data, which
  # a manifest that needs none would have it drop.
  defp kept(_environment, nil, _runtime), do: []
  defp kept(_environment, _application, %EhosYaml{database: %EhosYaml.Database{}}), do: []

  defp kept(environment, application, _runtime) do
    if Resources.used?(environment, application, "postgres"),
      do: [
        {:database_kept, %{"need" => "database"},
         "#{application.name} used a database in #{environment.name}, which stays bound"}
      ],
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

  defp principal(scope), do: scope && scope.person
end
