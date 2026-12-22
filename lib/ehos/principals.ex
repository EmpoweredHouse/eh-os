defmodule Ehos.Principals do
  @moduledoc """
  Labels each principal for display, whatever its kind (D-31): a person, an agent, a workload, a
  deployment identity or a recipient of the `ei` role. Each context labels its own principals; this one, above them all, puts their
  labels together, for any context that lists who did something, and for the audit record's lists,
  which `Ehos.Audit` keeps below every kind of principal.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Agents,
      Ehos.Applications,
      Ehos.Audit,
      Ehos.DeploymentIdentities,
      Ehos.EiRecipients,
      Ehos.Environments,
      Ehos.Workloads
    ],
    exports: []

  alias Ehos.Accounts
  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Agents
  alias Ehos.Applications
  alias Ehos.Audit
  alias Ehos.DeploymentIdentities
  alias Ehos.EiRecipients
  alias Ehos.Environments
  alias Ehos.Workloads

  @typedoc "How one principal is shown."
  @type label :: %{
          kind: :person | :agent | :workload | :deployment_identity | :recipient,
          label: String.t()
        }

  @typedoc "A place the audit record narrows to: an application or an environment, by its name."
  @type audit_place :: {:application, String.t()} | {:environment, String.t()}

  @doc """
  How each principal is shown, by id: a person by their email, an agent by its name and its
  owner's email, a workload by its application and environment (D-81), a deployment identity by
  its repository and application (D-110), and a recipient of the `ei` role by its name (D-EI). An
  id that names nobody is left out.
  """
  @spec labels([Ecto.UUID.t()]) :: %{Ecto.UUID.t() => label()}
  def labels(ids) do
    ids = Enum.uniq(ids)
    people = Accounts.labels(ids)
    agents = Agents.labels(ids)

    # Only the ids neither a person's nor an agent's are looked up among workloads.
    rest = Enum.reject(ids, &(is_nil(&1) or Map.has_key?(people, &1) or Map.has_key?(agents, &1)))

    workloads =
      for {id, label} <- if(rest == [], do: [], else: Workloads.labels(rest)),
          into: %{},
          do: {id, %{kind: :workload, label: label}}

    rest = Enum.reject(rest, &Map.has_key?(workloads, &1))

    identities =
      for {id, label} <- if(rest == [], do: [], else: DeploymentIdentities.labels(rest)),
          into: %{},
          do: {id, %{kind: :deployment_identity, label: label}}

    rest = Enum.reject(rest, &Map.has_key?(identities, &1))

    recipients =
      for {id, label} <- if(rest == [], do: [], else: EiRecipients.labels(rest)),
          into: %{},
          do: {id, %{kind: :recipient, label: label}}

    people
    |> Map.merge(agents)
    |> Map.merge(workloads)
    |> Map.merge(identities)
    |> Map.merge(recipients)
  end

  @doc """
  The audit record's newest rows inside the scopes where `scope` holds `ehos.audit.read`, each
  with its actor and subject labelled (`Ehos.Audit.list_events/3`).

  Takes the options of `Ehos.Audit.list_events/3`, with `where:` an `t:audit_place/0`, by name.
  A name that no application or environment has today narrows to no rows: what the caller asked
  for has no record they can read, and the answer does not tell whether the name was ever used.
  """
  @spec list_audit_events(Scope.t() | nil, keyword()) ::
          {:ok, [Audit.listed()]} | {:error, :forbidden}
  def list_audit_events(scope, opts \\ []) do
    case place_id(Keyword.get(opts, :where)) do
      :unknown -> nowhere(scope)
      where -> Audit.list_events(scope, &labels/1, Keyword.put(opts, :where, where))
    end
  end

  defp place_id(nil), do: nil

  defp place_id({:application, name}) when is_binary(name),
    do: place_id(:application, Applications.get_application_by_name(name))

  defp place_id({:environment, name}) when is_binary(name),
    do: place_id(:environment, Environments.get_environment_by_name(name))

  defp place_id(_kind, nil), do: :unknown
  defp place_id(kind, %{id: id}), do: {kind, id}

  defp nowhere(scope),
    do: if(Audit.read_scopes(scope) == [], do: {:error, :forbidden}, else: {:ok, []})

  @doc """
  The places `list_audit_events/2` can narrow to for `scope`, applications first, each kind in the
  order of its name. Someone who reads the record at the whole platform gets every application
  and every environment; someone who reads it in some applications gets those applications, and
  the environments where a binding names one. Empty for someone who reads none.
  """
  @spec audit_places(Scope.t() | nil) :: [audit_place()]
  def audit_places(scope) do
    held = Audit.read_scopes(scope)

    applications =
      if :platform in held,
        do: Applications.names(),
        else: held |> held_application_ids() |> Applications.get_applications() |> names()

    environments =
      if :platform in held,
        do: names(Environments.list_environments()),
        else: Environments.list_environments() |> Enum.filter(&held_in?(held, &1)) |> names()

    Enum.map(applications, &{:application, &1}) ++ Enum.map(environments, &{:environment, &1})
  end

  defp held_application_ids(held) do
    held
    |> Enum.flat_map(fn
      {:application, application_id} -> [application_id]
      {:application, application_id, _environment_id} -> [application_id]
      _other -> []
    end)
    |> Enum.uniq()
  end

  defp held_in?(held, %{id: id}), do: Enum.any?(held, &match?({:application, _a, ^id}, &1))

  defp names(records), do: records |> Enum.map(& &1.name) |> Enum.sort()

  @doc """
  The newest rows whose actor is `scope`'s person or an agent they own (D-82), each labelled
  (`Ehos.Audit.list_events_by/3`): what was done in their name, read with no capability. A refused
  row names its application and environment only where the person may open the application.
  Empty for a scope with no person.
  """
  @spec list_own_events(Scope.t() | nil, keyword()) :: [Audit.listed()]
  def list_own_events(scope, opts \\ [])

  def list_own_events(%Scope{person: %Person{id: person_id} = person}, opts),
    do:
      Audit.list_events_by(
        [person_id | Agents.owned_ids(person_id)],
        &labels/1,
        Keyword.put(opts, :shown_to, person)
      )

  def list_own_events(_scope, _opts), do: []
end
