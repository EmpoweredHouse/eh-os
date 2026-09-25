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

  @typedoc """
  The person acting, if any, and how the decision was asked for, which the audit record keeps
  (D-39): `:console` from the console, `:release` from a release command, and `:api` from EHOS's
  API, authenticated by a credential (D-33).
  """
  @type t :: %__MODULE__{person: Person.t() | nil, via: :console | :release | :api}

  defstruct person: nil, via: :console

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

  @doc "The scope of a release command run in the governance plane's container, where nobody signed in."
  @spec release() :: t()
  def release, do: %__MODULE__{via: :release}
end
