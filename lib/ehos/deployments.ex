defmodule Ehos.Deployments do
  @moduledoc """
  Deploying an application's image, with its manifest, to an environment (D-52, D-54).

  `preview/3` is the check before a person confirms a deployment: what the manifest's authority
  adds or takes away in that environment, which of its needs binds to what, and why the
  deployment would be refused. It decides nothing, so it changes nothing, and a preview allowed is
  not recorded; one refused for want of `ehos.application.deploy` is (D-46).
  """

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.{Application, EhosYaml, Manifest, ManifestVersion}
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Environments.Environment
  alias Ehos.Resources

  @deploy "ehos.application.deploy"
  @register "ehos.application.register"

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
    with :ok <- deploys_there(scope, environment),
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

  defp deploys_there(scope, environment) do
    held = Authority.scopes(principal(scope), @deploy)

    if Enum.any?(held, &reaches?(&1, environment)) do
      :ok
    else
      _ =
        Audit.refused(scope, "deployment.preview", :forbidden,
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
        {:refused, "the schema #{schema} starts with pg_, which PostgreSQL reserves"}

      {:error, {:schema_too_long, schema}} ->
        {:refused,
         "the schema #{schema} is longer than #{Resources.max_schema_length()} characters"}
    end
  end

  defp principal(scope), do: scope && scope.person
end
