defmodule Ehos.Principals do
  @moduledoc """
  Labels each principal for display, whatever its kind (D-31): a person, an agent, a workload or a
  deployment identity. Each context labels its own principals; this one, above them all, puts their
  labels together, for any context that lists who did something, and for the audit record's lists,
  which `Ehos.Audit` keeps below every kind of principal.
  """

  use Boundary,
    deps: [
      Ehos.Accounts,
      Ehos.Agents,
      Ehos.Audit,
      Ehos.DeploymentIdentities,
      Ehos.Workloads
    ],
    exports: []

  alias Ehos.Accounts
  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Agents
  alias Ehos.Audit
  alias Ehos.DeploymentIdentities
  alias Ehos.Workloads

  @typedoc "How one principal is shown."
  @type label :: %{
          kind: :person | :agent | :workload | :deployment_identity,
          label: String.t()
        }

  @doc """
  How each principal is shown, by id: a person by their email, an agent by its name and its
  owner's email, a workload by its application and environment (D-81), and a deployment identity
  by its repository and application (D-110). An id that names nobody is left out.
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

    people |> Map.merge(agents) |> Map.merge(workloads) |> Map.merge(identities)
  end

  @doc """
  The audit record's newest rows inside the scopes where `scope` holds `ehos.audit.read`, each
  with its actor and subject labelled (`Ehos.Audit.list_events/3`).
  """
  @spec list_audit_events(Scope.t() | nil, keyword()) ::
          {:ok, [Audit.listed()]} | {:error, :forbidden}
  def list_audit_events(scope, opts \\ []), do: Audit.list_events(scope, &labels/1, opts)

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
