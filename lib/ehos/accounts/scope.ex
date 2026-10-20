defmodule Ehos.Accounts.Scope do
  @moduledoc """
  Defines the scope of the caller to be used throughout the app.

  The `Ehos.Accounts.Scope` allows public interfaces to receive
  information about the caller, such as if the call is initiated from an
  end-user, and if so, which user. Additionally, such a scope can carry fields
  such as "super user" or other privileges for use in authorization checks,
  or to ensure specific code paths can only be accessed for a given scope.

  It is useful for logging as well as for scoping pubsub subscriptions and
  broadcasts when a caller subscribes to an interface or performs a particular
  action.

  Feel free to extend the fields on this struct to fit the needs of
  growing application requirements.
  """

  alias Ehos.Accounts.Person
  alias Ehos.DeploymentIdentities.DeploymentIdentity
  alias Ehos.Workloads.Workload

  @typedoc """
  The person acting, if any, and how the decision was asked for, which the audit record keeps
  (D-39): `:console` from the console, `:release` from a release command, and `:api` from EHOS's
  API, authenticated by a credential (D-33). Or, with no person, an application's workload calling
  EHOS's API as itself (D-81), which holds nothing a role gives. Or, with no person either, an
  application's deployment identity acting for the person in `on_behalf_of` (D-110): never in
  `person`, so a check that reads only `person` refuses it.
  """
  @type t :: %__MODULE__{
          person: Person.t() | nil,
          workload: Workload.t() | nil,
          deployment_identity: DeploymentIdentity.t() | nil,
          on_behalf_of: Person.t() | nil,
          via: :console | :release | :api | :governance
        }

  defstruct person: nil, workload: nil, deployment_identity: nil, on_behalf_of: nil, via: :console

  @doc """
  Creates a scope for the given person.

  Returns nil if no person is given.
  """
  def for_person(%Person{} = person) do
    %__MODULE__{person: person}
  end

  def for_person(nil), do: nil

  @doc """
  The scope of a call to EHOS's API by `person`, authenticated by a credential for the audience
  `ehos` (D-33).
  """
  @spec api(Person.t()) :: t()
  def api(%Person{} = person), do: %__MODULE__{person: person, via: :api}

  @doc """
  The scope of a call to EHOS's API by an application's workload, authenticated by a credential it
  took with the client credentials grant (D-81). It has no person, so every check of a capability
  refuses it; only reading the people asks its agreement instead.
  """
  @spec workload(Workload.t()) :: t()
  def workload(%Workload{} = workload), do: %__MODULE__{workload: workload, via: :api}

  @doc """
  The scope of a call to EHOS's API with a credential an application's workload exchanged for
  `person` (D-112): the person decides, and the workload carried it. Only the routes that grant a
  role under a rule admit it, so a check that reads `person` elsewhere never sees it; the audit
  record names both.
  """
  @spec presented(Person.t(), Workload.t()) :: t()
  def presented(%Person{} = person, %Workload{} = workload),
    do: %__MODULE__{person: person, workload: workload, via: :api}

  @doc """
  The scope of an application's deployment identity acting for `person` (D-110), who may be nil
  while the exchange has not found them. It has no `person`, so a check that reads only `person`
  refuses it; the person is read by name, from `on_behalf_of`, where D-110 allows it.
  """
  @spec deployment_identity(DeploymentIdentity.t(), Person.t() | nil) :: t()
  def deployment_identity(%DeploymentIdentity{} = identity, person),
    do: %__MODULE__{deployment_identity: identity, on_behalf_of: person, via: :api}

  @doc """
  The principal a check of a capability asks about: the person, a deployment identity carrying the
  person it acts for (D-110), or nil. `Ehos.Authority` allows a deployment identity only what its
  kind may do, so a check written for people refuses it unless it asks this way.
  """
  @spec principal(t() | nil) :: Person.t() | Ehos.Agents.Agent.t() | DeploymentIdentity.t() | nil
  # A person, or an agent, which a scope carries where a person would be (D-31).
  def principal(%__MODULE__{person: %{} = person}), do: person

  def principal(%__MODULE__{
        deployment_identity: %DeploymentIdentity{} = identity,
        on_behalf_of: person
      }),
      do: %{identity | on_behalf_of: person}

  def principal(_scope), do: nil

  @doc """
  The person a decision is the act of: the scope's person, or the person a deployment identity acts
  for (D-110), who becomes a deployment's `deployed_by` and an environment's creator.
  """
  @spec acting_person(t() | nil) :: Person.t() | Ehos.Agents.Agent.t() | nil
  def acting_person(%__MODULE__{person: %{} = person}), do: person

  def acting_person(%__MODULE__{
        deployment_identity: %DeploymentIdentity{},
        on_behalf_of: person
      }),
      do: person

  def acting_person(_scope), do: nil

  @doc "The scope of a release command run in the governance plane's container, where nobody signed in."
  @spec release() :: t()
  def release, do: %__MODULE__{via: :release}

  @doc """
  The scope of a decision the governance plane makes on its own, with nobody asking: an ephemeral
  environment's expiry (D-98, D-100). It holds nothing a role gives; only what decides so allows it.
  """
  @spec governance() :: t()
  def governance, do: %__MODULE__{via: :governance}
end
