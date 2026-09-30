defmodule Ehos.Deployments do
  @moduledoc """
  Deploying an application's image, with its manifest, to an environment (D-52, D-53, D-54, D-55).

  `preview/3` is the check before a person confirms a deployment: what the manifest's authority
  adds or takes away in that environment, which of its needs binds to what, and why the
  deployment would be refused. It decides nothing, so it changes nothing, and a preview allowed is
  not recorded; one refused for want of `ehos.application.deploy` is (D-46).

  `deploy/4` is the decision: in one transaction it keeps the manifest as a version, puts it in
  force, binds each need, writes the `EhosApplication` and `EhosDeployment` objects the operator
  realises, and records the deployment `activating` with both digests; or it refuses and records
  why, and nothing reaches the cluster (FM-28).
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

  # D-28: an image pinned by digest, as EhosDeployment's definition requires, of a bounded length.
  @image ~r/\A[^@\s]+@sha256:[a-f0-9]{64}\z/
  @max_image_length 512

  # A host name, which a public entry's address is, has at most 253 characters (RFC 1035).
  @max_host_length 253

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
    needs = needs(environment, parsed.manifest.application, parsed.manifest.runtime)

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
      needs: needs,
      refusals:
        for(%{need: need, binding: {:refused, reason}} <- needs, do: "needs.#{need}: #{reason}") ++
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
      %{need: need, asks: asks, binding: bind(environment, application, asks)}
    end
  end

  # D-54: a need is bound to a resource of its kind in the register, the one the application is
  # bound to in the environment or else the environment's default, and a deployment whose need
  # cannot be bound is refused before anything is written to the cluster (FM-28).
  defp bind(%Environment{name: name} = environment, application, %EhosYaml.Database{} = asks) do
    case Resources.resolve(environment, application, asks.engine, asks.version) do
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
          | :host_too_long
          | :schema_taken
          | :binding_moved
          | :cluster_refused
          | Ecto.Changeset.t()

  @doc """
  Deploys `image`, pinned by digest, with `document`, an `ehos.manifest/v2`, to `environment`, as
  a decision of `scope` (D-52, D-53).

  Refused, and recorded, without reading the document when the person holds
  `ehos.application.deploy` nowhere that reaches the environment (D-50), and without a decision
  when the image is not pinned by digest or the document is not a valid v2. Otherwise one
  transaction, which holds the environment's row so that deployments there follow one another and
  none passes its removal (D-58):

    1. `ehos.application.deploy` for the application there, or at the whole platform for one EHOS
       does not know yet; and `ehos.application.register` too when the manifest's authority digest
       is not the one in force (D-52);
    2. each need bound as `preview/3` says, or the deployment refused with why (FM-28);
    3. no entry named as another application's there (`ledger`'s `api` and `ledger-api`'s `web`),
       and no public entry's host longer than 253 characters (D-55);
    4. the manifest kept as a version, and put in force;
    5. the application's own binding made, or the one it has marked used, so its data does not
       move (D-54);
    6. the `EhosApplication` and the `EhosDeployment` written, a write that timed out confirmed
       by reading it back;
    7. the deployment recorded `activating`, with the image's digest and both of the manifest's.

  The cluster is asked while the environment's row is held: two of `Cluster.timeout/0` at most,
  and a third to confirm one that timed out.
  """
  @spec deploy(Scope.t() | nil, Environment.t(), String.t(), binary()) ::
          {:ok, Deployment.t()} | {:error, refusal()}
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

      Audit.decide(scope, "deployment.deploy", [capability: @deploy, details: details], fn ->
        decided(scope, environment, image, parsed)
      end)
    end
  end

  defp pinned(scope, image, about) do
    if byte_size(image) <= @max_image_length and image =~ @image do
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

    with {:ok, environment} <- held(environment),
         application = Applications.get_application_by_name(name),
         at = authority_scope(application, environment),
         :ok <- allowed(scope, @deploy, at),
         :ok <- authority_allowed(scope, application, environment, parsed, at),
         {:ok, bound} <- bound(environment, name, runtime),
         {:ok, names} <- named(environment, name, runtime) do
      version = Applications.record_version(scope.person, parsed)
      application = version.application

      with {:ok, activation} <-
             Applications.put_version_in_force(scope.person, version, environment),
           {:ok, data} <- claimed(environment, application, bound),
           :ok <-
             written(%{
               application: name,
               environment: environment.name,
               image: image,
               runtime: runtime,
               data: data
             }) do
        deployment = recorded(scope, application, environment, version, image, names)

        {:ok, deployment,
         scope: {:application, application.id, environment.id},
         details: %{
           "deployment_id" => deployment.id,
           "activation" => activation,
           "data" => data && %{"resource" => data.resource, "schema" => data.schema}
         }}
      end
    end
  end

  # D-58: the row is held for the rest of the decision, so deployments to the environment follow
  # one another, and none passes its removal.
  defp held(environment) do
    case Environments.lock_current(environment.id, :update) do
      nil -> {:error, :not_found}
      environment -> {:ok, environment}
    end
  end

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
         for %{asks: asks} <- needs do
           {:ok, resource, schema} =
             Resources.resolve(environment, application, asks.engine, asks.version)

           {asks.engine, resource, schema}
         end}

      reasons ->
        {:error, :unbound, details: %{"needs" => reasons}}
    end
  end

  # D-55: the names this deployment's entries have in the environment are no other application's
  # there, whatever state its deployment is in but failed or superseded, and a public entry's host
  # fits in a host name.
  defp named(environment, application, runtime) do
    names = Enum.map(runtime.serves, &Ehos.Cluster.entry_name(application, &1.name))

    domain = URI.parse(Credentials.issuer()).host

    long =
      for serve <- runtime.serves,
          serve.public,
          host =
            "#{Ehos.Cluster.entry_name(application, serve.name)}.#{environment.name}.#{domain}",
          String.length(host) > @max_host_length,
          do: host

    taken =
      Repo.all(
        from d in Deployment,
          join: a in assoc(d, :application),
          where:
            d.environment_id == ^environment.id and a.name != ^application and
              d.state in [:pending, :activating, :active] and fragment("? && ?", d.names, ^names),
          select: {a.name, d.names}
      )

    cond do
      long != [] ->
        {:error, :host_too_long, details: %{"host" => hd(long)}}

      taken != [] ->
        [{other, their_names} | _] = taken

        {:error, :name_taken,
         details: %{"names" => names -- (names -- their_names), "application" => other}}

      true ->
        {:ok, names}
    end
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

  # A write that timed out may have been made all the same: the object says whether it was.
  defp written(deployment) do
    name = Cluster.name(deployment.application, deployment.environment)

    with :ok <- cluster(Cluster.impl().apply_application(deployment.application)) do
      deployment |> Cluster.impl().apply_deployment() |> confirmed(name, deployment)
    end
  end

  defp confirmed({:error, :timeout} = timeout, name, deployment) do
    if Cluster.impl().deployment_spec(name) == {:ok, Cluster.spec(deployment)},
      do: :ok,
      else: cluster(timeout)
  end

  defp confirmed(result, _name, _deployment), do: cluster(result)

  defp cluster(:ok), do: :ok

  defp cluster({:error, reason}),
    do: {:error, :cluster_refused, details: %{"cluster" => Ehos.Cluster.describe(reason)}}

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
      state: :activating,
      deployed_by_id: scope.person.id
    })
  end

  defp principal(scope), do: scope && scope.person
end
