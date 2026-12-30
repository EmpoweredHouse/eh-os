defmodule Ehos.Accounts.Scope do
  @moduledoc """
  Who is calling a context function, and how the call came: the person or the principal acting, and
  the way the request reached EHOS. A context function that decides takes a scope first, checks what
  it holds against it, and records it in the audit record as the actor; a few take their check from
  the caller instead, and their docs say so.

  `for_person/1` makes a person's scope for the console; the other constructors make the scope of a
  call to EHOS's API, of a workload, of a deployment identity, of a recipient's read through the
  `ei` role, of the release command and of the governance plane's own decisions.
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
  `person`, so a check that reads only `person` refuses it. Or, with no person, a recipient reading
  through the `ei` role (D-EI), `:ei`, which holds nothing a role gives.
  """
  @type t :: %__MODULE__{
          person: Person.t() | nil,
          workload: Workload.t() | nil,
          deployment_identity: DeploymentIdentity.t() | nil,
          on_behalf_of: Person.t() | nil,
          recipient: %{required(:id) => Ecto.UUID.t(), optional(atom()) => term()} | nil,
          via: :console | :release | :api | :governance | :ei
        }

  defstruct person: nil,
            workload: nil,
            deployment_identity: nil,
            on_behalf_of: nil,
            recipient: nil,
            via: :console

  @doc """
  Creates a scope for the given person.

  Returns nil if no person is given.
  """
  @spec for_person(Person.t() | nil) :: t() | nil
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
  def deployment_identity(%{__struct__: _, application_id: _, reaches: _} = identity, person),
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
        deployment_identity: %{} = identity,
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
        deployment_identity: %{},
        on_behalf_of: person
      }),
      do: person

  def acting_person(_scope), do: nil

  @doc """
  The scope of a recipient's request through the `ei` role (D-EI), or of its token request. It has
  no person, so every check of a capability refuses it; it may read what the export documents in
  force export, and the domain feeds of the applications that export, never what a role grants.
  """
  @spec recipient(%{required(:id) => Ecto.UUID.t(), optional(atom()) => term()}) :: t()
  def recipient(%{id: _} = recipient), do: %__MODULE__{recipient: recipient, via: :ei}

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
