defmodule Ehos.Deployments.Checks do
  @moduledoc false

  # What the decision of Ehos.Deployments checks before it writes a deployment, which the preview
  # says too: who may deploy where, the manifest's version, the environment's owner, the needs and
  # their bindings, the names, what the environment keeps and the secrets; and the order the egress
  # hosts are shown in. deploys_there/3 and not_production/4 record the refusal they answer. Its
  # callers name Ehos.Deployments.

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.{Application, EhosYaml, Manifest}
  alias Ehos.Assistants
  alias Ehos.Audit
  alias Ehos.Authority
  alias Ehos.Credentials
  alias Ehos.Deployments.{Addresses, Cluster, Deployment, Reads}
  alias Ehos.EiExport
  alias Ehos.Environments.Environment
  alias Ehos.Repo
  alias Ehos.Resources
  alias Ehos.Resources.Check
  alias Ehos.Secrets
  alias Ehos.Services.Agreements

  import Ecto.Query, only: [from: 2]

  @deploy "ehos.application.deploy"

  # Literal in the queries, so that the partial indexes on these states serve every plan of them.
  @in_force Deployment.in_force()

  @spec deploys_there(Scope.t() | nil, Environment.t(), String.t()) :: :ok | {:error, :forbidden}
  def deploys_there(scope, environment, action)
      when action in ["deployment.deploy", "deployment.preview"] do
    held = Authority.scopes(Scope.principal(scope), @deploy)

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
  @spec reaches?(Authority.scope(), Environment.t()) :: boolean()
  def reaches?(:platform, _environment), do: true
  def reaches?({:application, _application_id}, _environment), do: true
  def reaches?({:application, _application_id, id}, %Environment{id: id}), do: true
  def reaches?(_scope, _environment), do: false

  @spec deployable({:ok, map()} | {:error, [String.t()]}) ::
          {:ok, Manifest.parsed()} | {:error, [String.t()]}
  def deployable({:ok, %{manifest: %Manifest{}}}) do
    {:error,
     [
       "a deployment needs an ehos.manifest/v2 or later: an ehos.manifest/v1 says nothing about the " <>
         "workload, what it needs, serves or is probed on"
     ]}
  end

  def deployable(parsed), do: parsed

  @spec authority_scope(Application.t() | nil, Environment.t()) :: Authority.scope()
  def authority_scope(nil, _environment), do: :platform

  def authority_scope(%Application{id: id}, %Environment{id: environment_id}),
    do: {:application, id, environment_id}

  @spec unresolved_secrets(Application.t() | nil, Environment.t(), EhosYaml.t()) :: [String.t()]
  def unresolved_secrets(application, environment, runtime) do
    case Secrets.resolve(application, environment, runtime.secrets) do
      {:ok, _secrets} -> []
      {:error, names} -> ["needs.secrets: #{unresolved(names, environment)}"]
    end
  end

  # D-99: a pinned version not kept counts as no value: the deployment could not be given it.
  defp unresolved(names, %Environment{name: name} = environment) do
    where =
      if environment.type == :ephemeral and environment.template_id,
        do: "in #{name} or as its template's default",
        else: "in #{name}"

    "#{Enum.join(names, ", ")} #{if length(names) == 1, do: "has", else: "have"} no value #{where}, " <>
      "or not the version pinned"
  end

  @spec needs(Environment.t(), String.t(), EhosYaml.t()) :: [map()]
  def needs(environment, application, %EhosYaml{database: database}) do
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
        checked(resource, name, schema)

      {:error, :unbound} ->
        {:refused, "#{name} has no resource bound for a #{asks.engine} database"}

      {:error, {:version, resource}} ->
        {:refused,
         "#{resource.name}, bound in #{name}, runs PostgreSQL #{resource.version}, and the " <>
           "manifest asks for #{asks.version}"}

      {:error, {:not_listed, resource}} ->
        {:refused, not_listed(resource, name)}

      {:error, {:across_the_line, resource}} ->
        {:refused,
         "#{resource.name}, bound in #{name}, does not serve " <>
           "#{String.replace(to_string(Resources.serves(environment)), "_", "-")} environments"}

      {:error, schema_refusal} ->
        {:refused, schema_refused(schema_refusal)}
    end
  end

  defp schema_refused({:schema_taken, schema}), do: "the schema #{schema} is another binding's"

  defp schema_refused({:schema_reserved, schema}),
    do: "the schema #{schema} is a name PostgreSQL reserves"

  defp schema_refused({:schema_too_long, schema}),
    do: "the schema #{schema} is longer than #{Resources.max_schema_length()} characters"

  # D-63: its first binding anywhere, checked against every environment.
  defp schema_refused({:schema_too_long_elsewhere, environments}),
    do:
      "its schema would be longer than #{Resources.max_schema_length()} characters in " <>
        Resources.listed(environments)

  @doc false
  # #1691: why a need gets no new schema on a resource the chart no longer lists, said where it is
  # resolved and where it is claimed.
  @spec not_listed(Ehos.Resources.Resource.t(), String.t()) :: String.t()
  def not_listed(resource, environment),
    do:
      "#{resource.name}, bound in #{environment}, is no longer listed by the chart, and EHOS " <>
        "makes no new schema on it"

  # D-170, FM-28: a database outside the installation takes a deployment only while the last check
  # of its entry as it is now passed, as the operator reads it; an instance has no such check.
  defp checked(resource, environment, schema) do
    case Resources.check(resource) do
      %Check{state: state, message: message} when state != :fit ->
        {:refused,
         "#{resource.name}, bound in #{environment}, is a database outside the installation " <>
           "that EHOS has not found fit: #{message}"}

      _fit_or_instance ->
        {:bound, "#{resource.name}, PostgreSQL #{resource.version}, schema #{schema}"}
    end
  end

  # D-105: production is reached only by promoting a candidate, the first time included. The
  # decision `decide_promoted/7` makes from an approved promotion is the only one made there.
  @spec not_production(Scope.t() | nil, Environment.t(), map(), String.t()) ::
          :ok | {:error, :promotion_required}
  def not_production(scope, %Environment{type: :production}, about, action) do
    _ =
      Audit.refused(scope, action, :promotion_required,
        capability: @deploy,
        details: about
      )

    {:error, :promotion_required}
  end

  def not_production(_scope, _environment, _about, _action), do: :ok

  # D-175: an application calls a utility service in a production environment only where the service
  # runs, so one it asks for has an active deployment there. An ephemeral environment of the
  # application holds no service, and its deployment runs without the address (D-98).
  @spec services_deployed(Environment.t(), EhosYaml.t()) :: :ok | {:error, [String.t()]}
  def services_deployed(
        %Environment{type: :production} = environment,
        %EhosYaml{services: [_ | _]} = runtime
      ) do
    asked = Enum.map(runtime.services, & &1.name)

    # #1706: only an active deployment counts. A caller deployed beside a first rollout that then
    # fails would lose the service's address with nobody told, so it waits for the rollout.
    states =
      Repo.all(
        from d in Deployment,
          join: a in assoc(d, :application),
          where:
            d.environment_id == ^environment.id and d.state in @in_force and
              a.kind == :service and a.name in ^asked,
          distinct: true,
          select: {a.name, d.state}
      )

    active = for {name, :active} <- states, do: name
    rolling_out = for {name, _state} <- states, name not in active, uniq: true, do: name

    case Enum.sort(asked -- active) do
      [] ->
        :ok

      missing ->
        {:error, Enum.map(missing, &not_active(&1, &1 in rolling_out, environment))}
    end
  end

  def services_deployed(_environment, _runtime), do: :ok

  defp not_active(name, true = _rolling_out?, environment),
    do:
      "needs.services: the utility service #{name} is still rolling out in " <>
        "#{environment.name}. Ask again once the deployment of #{name} there is " <>
        "active"

  defp not_active(name, false = _rolling_out?, environment),
    do:
      "needs.services: the utility service #{name} is not deployed in " <>
        "#{environment.name}. Promote it to #{environment.name} first, or remove it " <>
        "from needs.services"

  # #1614: a utility service's newest deployment gives its callers their address, so one that
  # serves nothing would cut off every application with a service agreement for it there. Refused,
  # naming them, until their service agreements are withdrawn. Read under the service's row, which
  # a service agreement for it takes too.
  @spec serves_its_callers(Environment.t(), Application.t() | nil, EhosYaml.t()) ::
          :ok | {:error, [String.t()]}
  def serves_its_callers(
        %Environment{} = environment,
        %Application{kind: :service, id: id} = service,
        %EhosYaml{serves: []}
      )
      when is_binary(id) do
    case Agreements.callers(id, environment.id) do
      [] ->
        :ok

      callers ->
        names = Enum.map_join(callers, ", ", & &1.name)

        {:error,
         [
           "serves: the utility service #{service.name} would serve nothing in " <>
             "#{environment.name}, where #{names} have a service agreement for it. Withdraw " <>
             "those service agreements first, or keep an entry in serves"
         ]}
    end
  end

  def serves_its_callers(_environment, _application, _runtime), do: :ok

  # D-98: an ephemeral environment belongs to one application, and only that one is deployed there.
  # An application EHOS does not know yet is not it.
  @spec its_own(Environment.t(), Application.t() | nil) :: :ok | {:error, :not_its_environment}
  def its_own(%Environment{application_id: nil}, _application), do: :ok
  def its_own(%Environment{application_id: id}, %Application{id: id}), do: :ok

  def its_own(%Environment{}, _other),
    do: {:error, :not_its_environment}

  @spec entry_names(String.t(), EhosYaml.t()) :: [String.t()]
  def entry_names(application, runtime),
    do: Enum.map(runtime.serves, &Ehos.Cluster.entry_name(application, &1.name))

  # D-55: what the deployment's objects are called is its own, and within the bounds of the names
  # it becomes: an entry's name is a DNS label, and a public one's host a host name. Each is a
  # refusal and its details, which Refusal.sentence/3 says.
  @spec naming(Environment.t(), String.t(), EhosYaml.t()) :: [{atom(), map()}]
  def naming(environment, application, runtime) do
    names = entry_names(application, runtime)
    domain = URI.parse(Credentials.issuer()).host

    too_long =
      for name <- names, String.length(name) > Addresses.max_label_length() do
        {:name_too_long, %{"name" => name}}
      end

    hosts =
      for serve <- runtime.serves,
          serve.public,
          host = Addresses.host(application, serve.name, environment, domain),
          String.length(host) > Addresses.max_host_length() do
        {:host_too_long, %{"host" => host}}
      end

    too_long ++
      hosts ++ taken(environment, application, names) ++ object(environment, application)
  end

  # Another application's deployment in force there holds its names: one that failed left the
  # objects of the one before it, which still has them, and one superseded has none of its own.
  defp taken(_environment, _application, []), do: []

  defp taken(environment, application, names) do
    latest =
      from d in Deployment,
        join: a in assoc(d, :application),
        where:
          d.environment_id == ^environment.id and a.name != ^application and
            d.state in @in_force,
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
  # deployment is in force, in an environment not removed.
  defp object(environment, application) do
    name = Cluster.name(application, environment.name)

    held_by =
      Repo.all(
        from d in Deployment,
          join: a in assoc(d, :application),
          join: e in assoc(d, :environment),
          where:
            d.object == ^name and d.state in @in_force and is_nil(e.removed_at) and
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
  @spec kept(Environment.t(), Application.t() | nil, EhosYaml.t()) :: [{atom(), map()}]
  def kept(_environment, nil, _runtime), do: []
  def kept(_environment, _application, %EhosYaml{database: %EhosYaml.Database{}}), do: []

  def kept(environment, application, _runtime) do
    if Resources.used?(environment, application, "postgres"),
      do: [{:database_kept, %{"need" => "database"}}],
      else: []
  end

  # D-99: each secret the workload declares, resolved where it is deployed, or the deployment is
  # refused, naming those that are not (as FM-28 refuses a need that cannot be bound).
  @spec resolved_secrets(Application.t() | nil, Environment.t(), EhosYaml.t()) ::
          {:ok, [map()]} | {:error, :secret_unresolved, [{:details, map()}]}
  def resolved_secrets(application, environment, %EhosYaml{secrets: declared}) do
    case Secrets.resolve(application, environment, declared, lock: true) do
      {:ok, secrets} -> {:ok, secrets}
      {:error, names} -> {:error, :secret_unresolved, details: %{"secrets" => names}}
    end
  end

  # D-EI: an application's export document, read as the deployment reads it: one EHOS refuses
  # does not refuse the deployment, which keeps the reasons. D-175 gives a utility service no
  # contract and no export query, so its part refuses the deployment, as its assistant document
  # does.
  @spec read_ei_export(Manifest.parsed(), binary()) ::
          {:ok, {:ok, EiExport.Document.kept()} | {:error, [String.t(), ...]}}
          | {:error, [String.t(), ...]}
  def read_ei_export(parsed, bytes) do
    case Manifest.kind(parsed.manifest) do
      :application -> {:ok, EiExport.read(bytes, parsed.manifest.application)}
      :service -> {:error, ["export document: a utility service carries none"]}
    end
  end

  # D-214: an application's assistant document, read as the deployment and its preview read it.
  @spec read_assistant(Manifest.parsed(), binary()) ::
          {:ok, Assistants.Document.kept()} | {:error, [String.t(), ...]}
  def read_assistant(parsed, bytes) do
    case Manifest.kind(parsed.manifest) do
      :application -> Assistants.read(bytes, parsed.authority)
      :service -> {:error, ["assistant document: a utility service carries none"]}
    end
  end

  # D-214: the capabilities `document` opens to an assistant that the document of a deployment that
  # may be in force hides, sorted, as the deployment counts them: the newest, and each before it
  # that is in force again when the newer ones fail (#2052).
  @spec assistant_opened(Application.t() | nil, Environment.t(), map() | nil) :: [String.t()]
  def assistant_opened(_application, _environment, nil), do: []

  def assistant_opened(nil, _environment, document), do: Applications.opened(nil, document)

  def assistant_opened(application, environment, document) do
    pair = {application.id, environment.id}

    [pair]
    |> Reads.assistant_document_ids_may_be_in_force()
    |> Map.get(pair, [nil])
    |> Enum.uniq()
    |> Enum.flat_map(&Applications.opened(Assistants.document(&1), document))
    |> Enum.uniq()
    |> Enum.sort()
  end

  # D-52, D-214: a deployment that puts another authority in force, or opens to an assistant what
  # a deployment that may be in force hides, needs what registering it needs.
  @spec registers?(String.t(), [String.t()]) :: boolean()
  def registers?("unchanged", []), do: false
  def registers?(_authority_change, _opened), do: true

  # D-135: the hosts are a set, shown in one order wherever they are, as the spec writes them.
  @spec sorted_egress([EhosYaml.Egress.t()]) :: [EhosYaml.Egress.t()]
  def sorted_egress(egress), do: Enum.sort_by(egress, &{&1.host, &1.port})
end
