defmodule Ehos.Authority do
  @moduledoc """
  Who may do what on the platform itself (D-31).

  EHOS governs itself the way an application is governed: a catalogue of capabilities under
  `ehos.`, platform roles made of them, and role bindings that give a role to a principal in a
  scope. The catalogue and the roles are code, versioned with EHOS. Every console and API action
  asks `allowed?/3` before it acts.

  A scope is the whole platform, one application, or one application in one environment:

      :platform
      {:application, application_id}
      {:application, application_id, environment_id}

  A binding at a scope holds at every scope inside it. Until applications exist (step 3), every
  binding is at the whole platform.
  """

  import Ecto.Query, warn: false

  alias Ehos.Accounts.{Person, Principal}
  alias Ehos.Authority.RoleBinding
  alias Ehos.Repo

  @type capability :: String.t()
  @type role :: String.t()
  @type scope ::
          :platform
          | {:application, Ecto.UUID.t()}
          | {:application, Ecto.UUID.t(), Ecto.UUID.t()}

  # D-31's first catalogue. `stage` is the roadmap stage whose action the capability allows first:
  # a capability can be bound before its action exists, and the console says when it arrives.
  @catalogue [
    %{
      name: "ehos.people.manage",
      description: "Invite, disable and re-enable people",
      stage: 4
    },
    %{
      name: "ehos.role_binding.manage",
      description: "Bind and unbind roles within the binder's scope",
      stage: 4
    },
    %{
      name: "ehos.application.register",
      description: "Submit an application manifest",
      stage: 4
    },
    %{name: "ehos.audit.read", description: "Read the audit record within scope", stage: 4},
    %{
      name: "ehos.application.deploy",
      description: "Deploy a release to an environment",
      stage: 5
    },
    %{name: "ehos.environment.manage", description: "Create and remove environments", stage: 5},
    %{
      name: "ehos.release.approve",
      description: "Approve a permission expansion or a promotion",
      stage: 8
    }
  ]

  @capability_names Enum.map(@catalogue, & &1.name)

  @roles %{
    "ehos.administrator" => @capability_names,
    "ehos.application_administrator" => [
      "ehos.role_binding.manage",
      "ehos.application.register",
      "ehos.application.deploy",
      "ehos.audit.read"
    ],
    "ehos.platform_operator" => [
      "ehos.environment.manage",
      "ehos.application.deploy",
      "ehos.audit.read"
    ]
  }

  # The roles that grant each capability, for allowed?/3.
  @roles_granting Map.new(@capability_names, fn capability ->
                    {capability, for({role, caps} <- @roles, capability in caps, do: role)}
                  end)

  @administrator "ehos.administrator"

  # An arbitrary key for PostgreSQL's advisory lock: "EHOS" in ASCII.
  @first_administrator_lock 0x45484F53

  @doc """
  The platform's capabilities, each with its `name`, a `description` and the roadmap `stage` whose
  action it allows first.
  """
  @spec catalogue() :: [%{name: capability(), description: String.t(), stage: pos_integer()}]
  def catalogue, do: @catalogue

  @doc "The platform roles and the capabilities each grants."
  @spec roles() :: %{role() => [capability()]}
  def roles, do: @roles

  @doc """
  Returns `capability` when it is in the catalogue, and raises otherwise, so an action cannot name
  a capability that does not exist.
  """
  @spec capability!(capability()) :: capability()
  def capability!(capability) when capability in @capability_names, do: capability

  def capability!(capability) do
    raise ArgumentError, "#{inspect(capability)} is not in the platform catalogue"
  end

  @doc """
  Whether `principal` holds `capability` at `scope`: whether a role bound to them at that scope, or
  at a scope that contains it, grants it.

  A person is passed as themselves: their id is their principal's (D-37). Nobody, `nil`, holds
  nothing.
  """
  @spec allowed?(Person.t() | Principal.t() | nil, capability(), scope()) :: boolean()
  def allowed?(principal, capability, scope) do
    capability = capability!(capability)
    scope!(scope)

    case principal do
      nil -> false
      %Person{id: id} -> bound?(id, Map.fetch!(@roles_granting, capability))
      %Principal{id: id} -> bound?(id, Map.fetch!(@roles_granting, capability))
    end
  end

  # Every binding is at the whole platform until step 3 adds the scope's columns, and the platform
  # contains every scope, so the scope does not narrow the query yet.
  defp bound?(principal_id, roles) do
    Repo.exists?(
      from b in RoleBinding, where: b.principal_id == ^principal_id and b.role in ^roles
    )
  end

  defp scope!(:platform), do: :ok
  defp scope!({:application, application_id}) when is_binary(application_id), do: :ok

  defp scope!({:application, application_id, environment_id})
       when is_binary(application_id) and is_binary(environment_id),
       do: :ok

  defp scope!(scope), do: raise(ArgumentError, "not a scope: #{inspect(scope)}")

  @doc """
  Makes `person` administrator of the whole platform, when nobody is (D-37).

  This is how the first person of a new installation gets the right to do everything. Once
  someone holds `ehos.administrator` of the platform, it does nothing: from then on, roles are
  bound in the console. The check and the binding hold an advisory lock, so two concurrent calls
  make one administrator.
  """
  @spec bind_first_administrator(Person.t()) :: {:ok, :bound | :administrator_exists}
  def bind_first_administrator(%Person{id: person_id}) do
    Repo.transact(fn ->
      _ = Repo.query!("SELECT pg_advisory_xact_lock($1)", [@first_administrator_lock])

      # Every binding is at the whole platform until step 3; from then on, only a binding at the
      # whole platform counts here.
      if Repo.exists?(from b in RoleBinding, where: b.role == @administrator) do
        {:ok, :administrator_exists}
      else
        Repo.insert!(%RoleBinding{principal_id: person_id, role: @administrator})
        {:ok, :bound}
      end
    end)
  end
end
