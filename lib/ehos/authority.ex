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

  A binding at a scope holds at every scope inside it.

  A principal is asked about through two protocols, each implemented by the context that owns the
  principal's struct, so this module names no context above it: `Ehos.Authority.Holder` for one
  that role bindings are bound to (a person, an agent), and `Ehos.Authority.Delegate` for one that
  acts for a person (a deployment identity, D-110).
  """

  use Boundary,
    deps: [Ehos.Repo],
    exports: [Delegate, Holder, Principal, RoleBinding]

  import Ecto.Query, warn: false

  alias Ehos.Authority.Delegate
  alias Ehos.Authority.Holder
  alias Ehos.Authority.RoleBinding
  alias Ehos.Repo

  @type capability :: String.t()
  @type role :: String.t()

  @typedoc """
  Whom a check asks about: a holder of role bindings (a person or an agent), or a delegate (a
  deployment identity). A principal's row alone, `Ehos.Authority.Principal`, is neither, and is
  not answered.
  """
  @type principal :: Holder.t() | Delegate.t()
  @type scope ::
          :platform
          | {:application, Ecto.UUID.t()}
          | {:application, Ecto.UUID.t(), Ecto.UUID.t()}

  # D-31's first catalogue. `stage` is the roadmap stage whose action the capability allows first:
  # a capability can be bound before its action exists, and the console says when it arrives.
  @catalogue [
    %{
      name: "ehos.people.manage",
      description: "Invite people, disable them and enable them again.",
      stage: 4
    },
    %{
      name: "ehos.role_binding.manage",
      description: "Bind roles to people and agents, and remove role bindings.",
      stage: 4
    },
    %{
      name: "ehos.application.register",
      description: "Register a version of an application manifest.",
      stage: 4
    },
    %{name: "ehos.audit.read", description: "Read the audit record.", stage: 4},
    %{
      name: "ehos.application.deploy",
      description:
        "Deploy an application to an environment that is not production. Make and remove its " <>
          "ephemeral environments, and ask for a promotion to production.",
      stage: 5
    },
    %{
      name: "ehos.environment.manage",
      description: "Create environments, and remove environments that are not production.",
      stage: 5
    },
    # D-100: removing production is harder than making it.
    %{
      name: "ehos.environment.remove_production",
      description: "Remove a production environment.",
      stage: 8
    },
    %{
      name: "ehos.resource.manage",
      description: "Set the class of a resource, and make resource bindings.",
      stage: 5
    },
    %{
      name: "ehos.release.approve",
      description: "Approve or refuse a promotion to production.",
      stage: 8
    },
    %{
      name: "ehos.people.read",
      description: "See the people of the installation.",
      stage: 11
    },
    # D-103: an application's secrets, apart from deploying it; a value is never read back (D-99).
    %{
      name: "ehos.secret.manage",
      description: "Set, rotate and delete the secrets of an application. EHOS shows no value.",
      stage: 8
    },
    # D-93, D-102: an application's logs within scope, and nothing of EHOS's own.
    %{
      name: "ehos.telemetry.read",
      description:
        "Read the logs of an application. They can contain the data of its users and the " <>
          "state of a process that crashed.",
      stage: 15
    },
    # D-102: EHOS's own logs, which hold no application's data, at the whole platform.
    %{
      name: "ehos.platform_telemetry.read",
      description: "Read the logs of EHOS itself.",
      stage: 15
    },
    # D-244: the security logs, the ingress controller's access log and the cluster's own
    # components, at the whole platform. An access line's path can hold the token of an
    # application's link, so no role but the administrator's holds it. The plan that builds it runs
    # beside the stages, after Stage 16.
    %{
      name: "ehos.security_telemetry.read",
      description:
        "Read the security logs: each request to an application, with the address of the " <>
          "client, and the logs of the cluster. A path can hold a token of an application.",
      stage: 16
    },
    # D-116: a person's database session on an application's data, reading its rows or writing
    # them too, never changing its structure. D-149, D-203: in a production environment each holds
    # only from a role binding of the two data roles at that application × environment, until it
    # ends (`allowed_by_name?/3`).
    %{
      name: "ehos.data.read",
      description:
        "Open a database session that reads an application's data in an environment. The data " <>
          "can contain personal data of its users. In production, only ehos.data_reader and " <>
          "ehos.data_writer bound in that environment give it, until their role binding ends.",
      stage: 14
    },
    %{
      name: "ehos.data.write",
      description:
        "Open a database session that also inserts, updates and deletes an application's rows " <>
          "in an environment. It never changes the tables. In production, only ehos.data_writer " <>
          "bound in that environment gives it, until its role binding ends.",
      stage: 14
    },
    # D-140: how far an application may send mail through EHOS, per environment. Mail to any
    # address is a way out for whatever the application holds, so only the administrator holds it.
    # The plan that builds it runs beside the stages, after Stage 16.
    %{
      name: "ehos.mail.manage",
      description: "Make, change and withdraw the mail agreement of an application.",
      stage: 16
    },
    # D-155: which application a domain of the company's own sends its people to, and so every
    # sign-in there. Only the administrator holds it, within the domains the installation allows.
    # The plan that builds it runs beside the stages, after Stage 16.
    %{
      name: "ehos.domain.manage",
      description: "Map a domain of the company to an application, and remove the mapping.",
      stage: 16
    },
    # D-214: which AI assistants' clients the people may sign in to EHOS from, and so to which
    # model's provider an application's data may leave. Only the administrator holds it. The plan
    # that builds it runs beside the stages, after Stage 16.
    %{
      name: "ehos.assistant_client.manage",
      description:
        "List and remove the AI assistant clients that people may sign in from. An assistant " <>
          "sends what it reads in an application to its provider.",
      stage: 16
    },
    # D-212: the installation's licenses, which say which Enterprise features a company uses. Only
    # the administrator holds it. The plan that builds it runs beside the stages, after Stage 16.
    %{
      name: "ehos.license.manage",
      description: "Read the installation's licenses and install one.",
      stage: 16
    },
    # D-EI: who may give a reader outside the installation, such as EI, the key with which it reads
    # what every production application exports. Only the administrator holds it.
    %{
      name: "ehos.ei_recipient.manage",
      description:
        "Add and remove the recipients that read what production applications export, and " <>
          "their keys. A recipient reads that data outside the installation.",
      stage: 16
    },
    # D-257: whether every person needs a second factor, and from which day, so who reaches any
    # application with a password alone. Only the administrator holds it.
    %{
      name: "ehos.second_factor_requirement.manage",
      description:
        "Require a second factor of every person from a date, move the date, and turn the " <>
          "requirement off.",
      stage: 16
    },
    # D-131: the console itself, which a person a process brought in through an application never
    # opens. Every other capability implies it.
    %{
      name: "ehos.console.use",
      description: "Open the console and the API of EHOS as yourself.",
      stage: 16
    }
  ]

  @capability_names Enum.map(@catalogue, & &1.name)

  @console "ehos.console.use"

  # D-80: whoever can invite and disable people can see them. D-131: whoever holds any capability
  # of EHOS opens its console.
  @implied %{
    "ehos.people.read" => ["ehos.people.manage"],
    @console => @capability_names -- [@console]
  }

  @declared_roles %{
    "ehos.administrator" => @capability_names,
    "ehos.application_administrator" => [
      "ehos.role_binding.manage",
      "ehos.application.register",
      "ehos.application.deploy",
      "ehos.audit.read",
      "ehos.telemetry.read",
      "ehos.secret.manage",
      # D-116: as it reads the application's logs, it reads its data, never writes it.
      "ehos.data.read"
    ],
    # D-102: running the platform reads EHOS's own logs, never an application's.
    "ehos.platform_operator" => [
      "ehos.environment.manage",
      "ehos.resource.manage",
      "ehos.application.deploy",
      "ehos.audit.read",
      "ehos.platform_telemetry.read"
    ],
    # D-102: reading an application's logs, bound on purpose, per application or environment.
    "ehos.log_reader" => ["ehos.telemetry.read"],
    # D-105: approving a promotion to production, bound per application or per application in one
    # production environment. No other role but the administrator's holds it, so an application's
    # administrators cannot bind it (D-31's escalation rule): whoever deploys does not approve.
    "ehos.process_owner" => ["ehos.release.approve"],
    # D-119: registering an application's authority without administering it, for a process owner
    # who approves a promotion that puts another authority in force. It holds no
    # `ehos.role_binding.manage`, so with `ehos.process_owner` it still cannot hand the approval to
    # someone who deploys.
    "ehos.registrar" => ["ehos.application.register"],
    # D-116: reading an application's data, bound on purpose. In production it holds only from a
    # binding there (D-149), until that binding ends (D-203).
    "ehos.data_reader" => ["ehos.data.read"],
    # D-116: writing an application's rows, bound only at one application × environment, so no
    # binding grants it in more than one environment.
    "ehos.data_writer" => ["ehos.data.read", "ehos.data.write"],
    # D-80: reading the directory without managing it. It holds only at the whole platform.
    "ehos.people_reader" => ["ehos.people.read"],
    # D-131: opening the console, and nothing more: what an invitation binds.
    "ehos.member" => [@console]
  }

  # What each role is for, in one or two sentences a person who chooses it reads first; what it
  # grants, capability by capability, is the catalogue's.
  @role_descriptions %{
    "ehos.administrator" =>
      "Grants every platform capability, so it includes every other platform role. " <>
        "Bind it at the whole platform to the people who run the installation. " <>
        "In production it does not open the data: bind ehos.data_reader or ehos.data_writer there.",
    "ehos.application_administrator" =>
      "Runs an application: deploys it, manages its secrets and role bindings, and reads its " <>
        "logs. It cannot approve a promotion to production. In production it does not open the " <>
        "data: bind ehos.data_reader there.",
    "ehos.platform_operator" =>
      "Runs the platform: environments, resources and deployments. " <>
        "It reads the logs of EHOS, not the logs of an application.",
    "ehos.log_reader" =>
      "Reads the logs of an application. The logs can contain the data of its users.",
    "ehos.process_owner" =>
      "Approves or refuses a promotion to production. Bind it at the whole platform, at an " <>
        "application or in a production environment.",
    "ehos.registrar" =>
      "Registers a version of an application manifest, without deploying it. A process owner " <>
        "needs it to approve a promotion that changes the roles of the application.",
    "ehos.data_reader" =>
      "Opens database sessions that read the data of an application. The data can contain " <>
        "personal data. In production it applies only when it is bound in that environment, " <>
        "and that role binding ends.",
    "ehos.data_writer" =>
      "Opens database sessions that read and write the rows of an application in one " <>
        "environment. It applies only in one environment of one application. In production its " <>
        "role binding ends.",
    "ehos.people_reader" =>
      "Sees the people of the installation. It applies only at the whole platform.",
    "ehos.member" =>
      "Opens the console and the API of EHOS. EHOS binds it to each person who is invited."
  }

  # Each role with what it implies, so every reader of roles/0 sees what allowed?/3 answers.
  @roles Map.new(@declared_roles, fn {role, caps} ->
           implied =
             for {capability, by} <- @implied, Enum.any?(by, &(&1 in caps)), do: capability

           {role, Enum.uniq(caps ++ implied)}
         end)

  # D-82: what registers, deploys and runs the platform. Holding one of them anywhere opens the
  # platform's environments and resources; the others do not.
  @platform_capabilities [
    "ehos.application.register",
    "ehos.application.deploy",
    "ehos.release.approve",
    "ehos.environment.manage",
    "ehos.environment.remove_production",
    "ehos.resource.manage"
  ]

  # D-80: the roles that hold only at the whole platform, refused anywhere else.
  @platform_only_roles ["ehos.people_reader", "ehos.member"]

  # D-105: the roles that approve only in production, refused in one environment that is not
  # production, where they would approve nothing (#554).
  @production_only_roles ["ehos.process_owner"]

  # D-116: the roles that hold only at one application × environment, refused at a wider scope.
  @environment_only_roles ["ehos.data_writer"]

  # D-149: the capabilities that, in a production environment, hold only from a binding there.
  @by_name_in_production ["ehos.data.read", "ehos.data.write"]

  # D-203: the only roles that hold them there, and only from a role binding whose end has not
  # passed. A wider role bound there by name holds neither.
  @production_data_roles ["ehos.data_reader", "ehos.data_writer"]

  # The roles that grant each capability, for allowed?/3.
  @roles_granting Map.new(@capability_names, fn capability ->
                    {capability, for({role, caps} <- @roles, capability in caps, do: role)}
                  end)

  # D-203: of the roles that grant each of them, the two that hold it in production.
  @roles_by_name Map.new(@by_name_in_production, fn capability ->
                   {capability,
                    Enum.filter(@roles_granting[capability], &(&1 in @production_data_roles))}
                 end)

  @administrator "ehos.administrator"
  @member "ehos.member"
  # D-110: all a deployment identity may ever be allowed.
  @identity_capabilities ["ehos.application.deploy", "ehos.application.register"]

  # An arbitrary key for PostgreSQL's advisory lock: "EHOS" in ASCII. Every change to role
  # bindings, and to who administers the platform, takes it (D-47).
  @bindings_lock 0x45484F53

  @doc """
  The platform's capabilities, each with its `name`, a `description` and the roadmap `stage` whose
  action it allows first.
  """
  @spec catalogue() :: [%{name: capability(), description: String.t(), stage: pos_integer()}]
  def catalogue, do: @catalogue

  @doc """
  The platform roles and the capabilities each grants, what a capability it grants implies
  included: `ehos.people.manage` implies `ehos.people.read` (D-80).
  """
  @spec roles() :: %{role() => [capability()]}
  def roles, do: @roles

  if Map.keys(@role_descriptions) |> Enum.sort() != Map.keys(@declared_roles) |> Enum.sort() do
    raise CompileError, description: "each platform role needs exactly one description"
  end

  # Each role with the other roles whose every capability it grants: holding it, they add nothing.
  # Never `ehos.member`, which every role grants but which an invitation binds to outlast them: a
  # person told to remove it would lose the console with their last other role (D-131).
  @included Map.new(@roles, fn {role, caps} ->
              {role,
               for(
                 {other, other_caps} <- Enum.sort(@roles),
                 other not in [role, @member],
                 Enum.all?(other_caps, &(&1 in caps)),
                 do: other
               )}
            end)

  # Two roles with the same capabilities would each include the other, and a person told that
  # both add nothing could remove both.
  for {role, caps} <- @roles, {other, other_caps} <- @roles, role < other do
    if Enum.sort(caps) == Enum.sort(other_caps) do
      raise CompileError, description: "#{role} and #{other} grant the same capabilities"
    end
  end

  @doc """
  The other platform roles that `role` includes: it grants every capability each of them grants,
  so where it holds, binding one of them adds nothing. `ehos.administrator` includes every other
  role but `ehos.member`, which is never among them: it keeps the console open once every other
  role is gone.
  """
  @spec included_roles(role()) :: [role()]
  def included_roles(role), do: Map.get(@included, role, [])

  @doc """
  What the platform role `role` is for, as a person who chooses it reads it first: who holds it,
  and for which work. What it grants is in `roles/0` and `catalogue/0`.
  """
  @spec role_description(role()) :: String.t()
  def role_description(role), do: Map.fetch!(@role_descriptions, role)

  @doc """
  The capabilities that register, deploy and run the platform (D-82): holding any of them, at any
  scope, opens the platform's environments and resources.
  """
  @spec platform_capabilities() :: [capability()]
  def platform_capabilities, do: @platform_capabilities

  @doc """
  Whether `principal` holds any of `capabilities` at any scope (D-82). For a person it is one
  query; an agent's are asked one by one, each within what its owner holds (D-47).
  """
  @spec holds_any?(principal() | nil, [capability()]) :: boolean()
  def holds_any?(nil, capabilities) do
    _ = Enum.each(capabilities, &capability!/1)
    false
  end

  def holds_any?(principal, capabilities),
    do: holds_any_as(Delegate.impl_for(principal), principal, capabilities)

  # A holder that no one owns, a person, is one query; an agent, and a delegate, are asked
  # capability by capability.
  defp holds_any_as(nil, holder, capabilities) do
    case Holder.owner(holder) do
      nil -> Repo.exists?(granting(holder, capabilities))
      _owner -> Enum.any?(capabilities, &(scopes(holder, &1) != []))
    end
  end

  defp holds_any_as(_delegate, delegate, capabilities),
    do: Enum.any?(capabilities, &(scopes(delegate, &1) != []))

  @doc """
  Whether `principal` may open the console and EHOS's API as themselves (D-131): whether they hold
  `ehos.console.use`, which `ehos.member` and every other EHOS capability give, at any scope.
  """
  @spec console?(principal() | nil) :: boolean()
  def console?(principal), do: holds_any?(principal, [@console])

  @doc "The role an invitation into the installation binds (D-131)."
  @spec member_role() :: role()
  def member_role, do: @member

  @doc """
  Binds `ehos.member` to `person` at the whole platform, unless they hold it (D-131): what an
  invitation into the installation does, in the invitation's own decision. The caller holds the
  bindings' lock (`lock_bindings/0`) in its transaction.
  """
  @spec bind_member(%{:id => Ecto.UUID.t(), optional(atom()) => term()}) ::
          {:bound, RoleBinding.t()} | :held
  def bind_member(%{id: person_id}) do
    if Repo.exists?(
         from b in RoleBinding,
           where: b.principal_id == ^person_id and b.role == @member and is_nil(b.application_id)
       ) do
      :held
    else
      {:bound, Repo.insert!(%RoleBinding{principal_id: person_id, role: @member})}
    end
  end

  @doc """
  Whether `principal` holds a role in an application, as a grant through one binds (D-112): with
  `console?/1`, what tells a person an application brought in (D-207).
  """
  @spec application_role?(%{:id => Ecto.UUID.t(), optional(atom()) => term()}) :: boolean()
  def application_role?(%{id: principal_id}) do
    Repo.exists?(
      from b in RoleBinding,
        where: b.principal_id == ^principal_id and not is_nil(b.application_id),
        where: ^unended()
    )
  end

  @doc "Whether `role` may be bound only at the whole platform (D-80)."
  @spec platform_only?(role()) :: boolean()
  def platform_only?(role), do: role in @platform_only_roles

  @doc """
  Whether `role` may be bound in one environment only when it is a production one (D-105): at
  the platform or at an application it holds in each of its production environments.
  """
  @spec production_only?(role()) :: boolean()
  def production_only?(role), do: role in @production_only_roles

  @doc "Whether `role` may be bound only at one application × environment (D-116)."
  @spec environment_only?(role()) :: boolean()
  def environment_only?(role), do: role in @environment_only_roles

  @doc """
  The capabilities that, in a production environment, a principal holds only from a role binding
  of `ehos.data_reader` or `ehos.data_writer` at that application × environment, until it ends,
  whatever they hold at a wider scope or from another role (D-149, D-203).
  """
  @spec by_name_in_production() :: [capability()]
  def by_name_in_production, do: @by_name_in_production

  @doc """
  The roles whose role binding in a production environment ends and has a reason, and the only
  ones that hold `by_name_in_production/0` there (D-203): `ehos.data_reader` and `ehos.data_writer`.
  """
  @spec production_data_roles() :: [role()]
  def production_data_roles, do: @production_data_roles

  @doc """
  Whether `principal` holds `capability` in a production environment, `scope`, as D-149 and D-203
  ask of reading or writing its data: from a role binding of `ehos.data_reader` or
  `ehos.data_writer` at exactly that application × environment whose end is set and has not
  passed. A role binding at the whole platform or at the application counts for nothing, and so
  does a wider role bound there, or one of the two with no end. A delegate holds nothing so; an
  agent holds it only where its owner holds it too (D-47).
  """
  @spec allowed_by_name?(
          principal() | nil,
          capability(),
          {:application, Ecto.UUID.t(), Ecto.UUID.t()}
        ) ::
          boolean()
  def allowed_by_name?(principal, capability, scope),
    do: holding_by_name(principal, capability, scope) != nil

  @doc """
  The role binding through which `principal` holds `capability` in a production environment,
  `scope`, as `allowed_by_name?/3` decides it: of the role bindings that hold it there, the one
  whose end is latest, or nil when none holds it. One query decides both whether the principal
  holds it and when that ends: a data session in production ends with it (D-203).

  For an agent, the agent's own role binding, held only where its owner holds the capability by
  name too; a data session is a person's, so no session ends with an agent's.
  """
  @spec holding_by_name(
          principal() | nil,
          capability(),
          {:application, Ecto.UUID.t(), Ecto.UUID.t()}
        ) :: RoleBinding.t() | nil
  def holding_by_name(nil, capability, _scope) do
    _ = by_name!(capability)
    nil
  end

  def holding_by_name(
        principal,
        capability,
        {:application, application_id, environment_id} = scope
      )
      when is_binary(application_id) and is_binary(environment_id) do
    roles = Map.fetch!(@roles_by_name, by_name!(capability))

    if Delegate.impl_for(principal) == nil and owner_by_name?(principal, capability, scope) do
      Repo.one(
        from b in granting_roles(principal, roles),
          where: b.application_id == ^application_id and b.environment_id == ^environment_id,
          where: not is_nil(b.expires_at),
          order_by: [desc: b.expires_at],
          limit: 1
      )
    end
  end

  defp by_name!(capability) when capability in @by_name_in_production, do: capability

  defp by_name!(capability) do
    raise ArgumentError,
          "#{inspect(capability)} is not held by name in production; ask allowed?/3"
  end

  # An agent holds a capability by name only where its owner holds it by name too (D-47).
  defp owner_by_name?(principal, capability, scope) do
    case owner(principal) do
      nil -> true
      owner -> allowed_by_name?(owner, capability, scope)
    end
  end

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
  The capabilities of an application's own page in the console, `EhosWeb.ApplicationLive`: whoever
  holds one within the application, at an environment of it included, may open the application.
  A person's own record shows a refused row's application only to them (#1689).
  """
  @spec application_page() :: [capability()]
  def application_page, do: ["ehos.application.register", "ehos.application.deploy"]

  @doc """
  Whether `principal` holds `capability` at `scope`: whether a role bound to them at that scope, or
  at a scope that contains it, grants it.

  A person is passed as themselves: their id is their principal's (D-37). Nobody, `nil`, holds
  nothing, and neither does a disabled person: their bindings stay, and hold again once they are
  re-enabled. An agent holds a capability only where its owner holds it too, at the moment of
  asking (FM-18, D-47), so an agent of a disabled owner holds nothing.
  """
  @spec allowed?(principal() | nil, capability(), scope()) :: boolean()
  def allowed?(nil, capability, _scope) do
    _ = capability!(capability)
    false
  end

  def allowed?(principal, capability, scope),
    do: allowed_as(Delegate.impl_for(principal), principal, capability, scope)

  defp allowed_as(nil, holder, capability, scope) do
    Repo.exists?(from b in granting(holder, capability), where: ^containing(scope)) and
      within_owner?(holder, capability, scope)
  end

  # D-110: a delegate, a deployment identity, holds no role. It is allowed deploying, and registering the
  # authority a first deployment puts in force (D-52), on its own application, and in an
  # environment only an ephemeral one of it; never anything else, anywhere else; and only while the
  # person it acts for holds the same there.
  defp allowed_as(_delegate, delegate, capability, scope) do
    capability!(capability) in @identity_capabilities and
      delegate_reaches?(delegate, capability, scope) and
      allowed?(Delegate.acts_for(delegate), capability, scope)
  end

  @doc """
  The person who owns `principal`, when it is an agent, or `nil` for a person and a deployment
  identity (D-37). Only the person's id is set: ask `allowed?/3` about them, which reads whether
  they are disabled.
  """
  @spec owner(principal() | nil) :: Holder.t() | nil
  def owner(nil), do: nil
  def owner(principal), do: owner_as(Delegate.impl_for(principal), principal)

  defp owner_as(nil, holder), do: Holder.owner(holder)
  defp owner_as(_delegate, _principal), do: nil

  # Deploying at its application, to make an ephemeral environment of it (D-98); deploying and
  # registering in an environment only when it is one that the delegate reaches: an ephemeral one
  # of its application, not removed, and the one it is pinned to by name, if any (D-121).
  defp delegate_reaches?(delegate, "ehos.application.deploy", {:application, app}),
    do: Delegate.application_id(delegate) == app

  defp delegate_reaches?(delegate, _capability, {:application, app, env}),
    do: Delegate.application_id(delegate) == app and Delegate.reaches?(delegate, env)

  defp delegate_reaches?(_delegate, _capability, _scope), do: false

  defp within_owner?(principal, capability, scope) do
    case owner(principal) do
      nil -> true
      owner -> allowed?(owner, capability, scope)
    end
  end

  @doc """
  The scopes at which `principal` holds `capability`: one for each binding that grants it. They
  are what the principal may act on, for a page that lists or filters by scope. An agent's are
  narrowed to where its owner holds it too (D-47): a binding of the agent's at a scope its owner
  holds it at stays, and one at a wider scope gives way to the owner's scopes inside it.
  """
  @spec scopes(principal() | nil, capability()) :: [scope()]
  def scopes(nil, capability) do
    _ = capability!(capability)
    []
  end

  def scopes(principal, capability),
    do: scopes_as(Delegate.impl_for(principal), principal, capability)

  defp scopes_as(nil, holder, capability) do
    Repo.all(
      from b in granting(holder, capability),
        distinct: true,
        select: {b.application_id, b.environment_id}
    )
    |> Enum.map(fn {application_id, environment_id} ->
      scope_of(application_id, environment_id)
    end)
    |> within_owner(holder, capability)
  end

  # D-110: the ephemeral environments of its application where the person it acts for holds the
  # capability, each as its own scope, so no scope it holds contains production or another
  # application.
  defp scopes_as(_delegate, delegate, capability) do
    if capability!(capability) in @identity_capabilities do
      app = Delegate.application_id(delegate)
      held = scopes(Delegate.acts_for(delegate), capability)

      delegate
      |> Delegate.environment_ids()
      |> Enum.map(&{:application, app, &1})
      |> Enum.filter(fn scope -> Enum.any?(held, &contains?(&1, scope)) end)
    else
      []
    end
  end

  @typedoc "The scopes of each capability a principal holds, as `scopes/2` gives them."
  @type held :: %{capability() => [scope()]}

  @doc """
  The scopes of every capability that `principal` holds, as `scopes/2` gives each, and no key for
  a capability it does not hold: for a page that asks several checks about one principal. For a
  person it is one query; an agent's and a delegate's are asked capability by capability.
  """
  @spec held(principal() | nil) :: held()
  def held(nil), do: %{}
  def held(principal), do: held_as(Delegate.impl_for(principal), principal)

  defp held_as(nil, holder) do
    case Holder.owner(holder) do
      nil -> held_by_bindings(holder)
      _owner -> held_one_by_one(holder)
    end
  end

  defp held_as(_delegate, delegate), do: held_one_by_one(delegate)

  defp held_by_bindings(holder) do
    holder
    |> granting_roles(Map.keys(@roles))
    |> select([b], {b.role, b.application_id, b.environment_id})
    |> distinct(true)
    |> Repo.all()
    |> Enum.flat_map(fn {role, application_id, environment_id} ->
      scope = scope_of(application_id, environment_id)
      for capability <- Map.fetch!(@roles, role), do: {capability, scope}
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {capability, scopes} -> {capability, Enum.uniq(scopes)} end)
  end

  defp held_one_by_one(principal) do
    for capability <- @capability_names,
        scopes <- [scopes(principal, capability)],
        scopes != [],
        into: %{},
        do: {capability, scopes}
  end

  @doc """
  The principals bound a role that grants `capability` at `scope`, or at a scope that contains it,
  each by id with the scopes of those role bindings, the nearest first: a binding on the whole
  platform, on the application or on the environment itself. It reads role bindings alone, so it
  keeps agents and disabled people: `Ehos.Accounts.people_holding/2` leaves them out. A role
  binding past its end is left out (D-203).
  """
  @spec holding(capability(), scope()) :: [{Ecto.UUID.t(), [scope()]}]
  def holding(capability, scope) do
    roles = Map.fetch!(@roles_granting, capability!(capability))

    from(b in RoleBinding,
      where: b.role in ^roles,
      where: ^containing(scope),
      where: ^unended(),
      distinct: true,
      select: {b.principal_id, b.application_id, b.environment_id}
    )
    |> Repo.all()
    |> Enum.group_by(&elem(&1, 0), fn {_principal_id, application_id, environment_id} ->
      scope_of(application_id, environment_id)
    end)
    |> Enum.map(fn {principal_id, scopes} ->
      {principal_id, Enum.sort_by(scopes, &nearness/1, :desc)}
    end)
  end

  defp scope_of(nil, nil), do: :platform
  defp scope_of(application_id, nil), do: {:application, application_id}

  defp scope_of(application_id, environment_id),
    do: {:application, application_id, environment_id}

  defp nearness(:platform), do: 0
  defp nearness({:application, _application_id}), do: 1
  defp nearness({:application, _application_id, _environment_id}), do: 2

  defp within_owner(scopes, principal, capability) do
    case owner(principal) do
      nil -> scopes
      owner -> narrowed(scopes, owner, capability)
    end
  end

  # A scope the owner holds `capability` at stays; a wider one gives way to the owner's inside it.
  defp narrowed(scopes, owner, capability) do
    owners = scopes(owner, capability)

    scopes
    |> Enum.flat_map(&owner_scopes_within(&1, owners))
    |> Enum.uniq()
  end

  # In memory: the owner holds `capability` at `scope` exactly when one of their scopes contains it.
  defp owner_scopes_within(scope, owners) do
    if Enum.any?(owners, &contains?(&1, scope)),
      do: [scope],
      else: Enum.filter(owners, &contains?(scope, &1))
  end

  @doc """
  Whether the scope `outer` contains `inner`: the platform contains everything, an application
  contains itself and its environments, and an environment contains only itself.
  """
  @spec contains?(scope(), scope()) :: boolean()
  def contains?(:platform, _inner), do: true
  def contains?({:application, a}, {:application, a}), do: true
  def contains?({:application, a}, {:application, a, _e}), do: true
  def contains?({:application, a, e}, {:application, a, e}), do: true
  def contains?(_outer, _inner), do: false

  # The holder's bindings of a role that grants `capability`, or any of a list of them, narrowed
  # by the holder's context to those that count: a disabled person's are left out.
  defp granting(holder, capabilities) when is_list(capabilities) do
    roles =
      capabilities |> Enum.flat_map(&Map.fetch!(@roles_granting, capability!(&1))) |> Enum.uniq()

    granting_roles(holder, roles)
  end

  defp granting(holder, capability),
    do: granting_roles(holder, Map.fetch!(@roles_granting, capability!(capability)))

  defp granting_roles(holder, roles) do
    principal_id = Holder.id(holder)

    Holder.counting(
      holder,
      from(b in RoleBinding,
        where: b.principal_id == ^principal_id and b.role in ^roles,
        where: ^unended()
      )
    )
  end

  @doc """
  The condition, on a query of `RoleBinding`, that a role binding's end has not passed: one with
  no end, or with an end later than the governance plane's clock, to the second (D-203). Every
  read that decides what a principal holds asks it, so a role binding past its end grants nothing
  before the watch removes it.
  """
  @spec unended() :: Ecto.Query.dynamic_expr()
  def unended do
    now = ended_by()
    dynamic([b], is_nil(b.expires_at) or b.expires_at > ^now)
  end

  @doc """
  Whether a role binding's end `expires_at` has passed, as `unended/0` decides it in a query: one
  with no end never has.
  """
  @spec ended?(DateTime.t() | nil) :: boolean()
  def ended?(nil), do: false
  def ended?(%DateTime{} = expires_at), do: DateTime.compare(expires_at, ended_by()) != :gt

  # Truncated, an end in the current second has passed: a read fails closed.
  defp ended_by, do: DateTime.utc_now(:second)

  # The bindings whose scope contains `scope`: the whole platform always; the application for the
  # application and its environments; the environment for itself.
  defp containing(:platform), do: dynamic([b], is_nil(b.application_id))

  defp containing({:application, application_id}) when is_binary(application_id) do
    dynamic(
      [b],
      is_nil(b.application_id) or
        (b.application_id == ^application_id and is_nil(b.environment_id))
    )
  end

  defp containing({:application, application_id, environment_id})
       when is_binary(application_id) and is_binary(environment_id) do
    dynamic(
      [b],
      is_nil(b.application_id) or
        (b.application_id == ^application_id and
           (is_nil(b.environment_id) or b.environment_id == ^environment_id))
    )
  end

  defp containing(scope), do: raise(ArgumentError, "not a scope: #{inspect(scope)}")

  @doc """
  Makes `person` administrator of the whole platform, when nobody is (D-37).

  This is how the first person of a new installation gets the right to do everything. Once
  someone holds `ehos.administrator` of the platform, it does nothing: from then on, roles are
  bound in the console. The check and the binding hold an advisory lock, so two concurrent calls
  make one administrator.
  """
  @spec bind_first_administrator(%{:id => Ecto.UUID.t(), optional(atom()) => term()}) ::
          {:ok, :bound | :administrator_exists}
  def bind_first_administrator(%{id: person_id}) do
    Repo.transact(fn ->
      :ok = lock_bindings()

      # Only an administrator of the whole platform counts: one bound at an application does not
      # administer the platform.
      if Repo.exists?(
           from b in RoleBinding, where: b.role == @administrator and is_nil(b.application_id)
         ) do
        {:ok, :administrator_exists}
      else
        Repo.insert!(%RoleBinding{principal_id: person_id, role: @administrator})
        {:ok, :bound}
      end
    end)
  end

  @doc """
  Takes the transaction-scoped lock that every change to role bindings, and to who administers the
  platform, holds (D-47): binding and removing a role, the first administrator's binding,
  disabling and re-enabling a person, and every invitation. What such a change checks, the
  bindings of whoever makes it included, cannot then change until it commits.

  Call it inside a transaction, before reading anything the decision rests on.

  A decision that only reads bindings, as a sign-in does, takes it `:shared`: it waits for every
  change, and changes wait for it, but such decisions do not wait for each other: among them
  sign-in, renewal, terminals, a deployment identity's exchange, requesting, approving, refusing
  and withdrawing a promotion, deploying, setting and deleting a secret and issuing a credential in
  the console (#553). Each takes it first in its transaction, before any other lock, as a change
  does, so neither waits for the other while holding something it needs.
  """
  @spec lock_bindings(:exclusive | :shared) :: :ok
  def lock_bindings(mode \\ :exclusive)

  # One lock for the installation. The test suite's sandbox keeps each test in a transaction of its
  # own until it ends, which no other test sees, so there it is one lock per connection
  # (`config/test.exs`): one lock would order tests that cannot affect each other, and deadlock two
  # that each decide and then bind. A test outside the sandbox (`Ehos.Unboxed`) takes the
  # installation's one lock again, through `Ehos.Authority.LockScope` (#553). Only a build compiled
  # so asks it: a release whose run-time configuration sets the key refuses to boot, so nothing at
  # run time turns D-47 off.
  if Elixir.Application.compile_env(:ehos, [__MODULE__, :bindings_lock]) == :per_connection do
    alias Ehos.Authority.LockScope

    def lock_bindings(:exclusive) do
      _ =
        if per_connection?(),
          do: Repo.query!("SELECT pg_advisory_xact_lock($1, pg_backend_pid())", [@bindings_lock]),
          else: Repo.query!("SELECT pg_advisory_xact_lock($1)", [@bindings_lock])

      :ok
    end

    def lock_bindings(:shared) do
      _ =
        if per_connection?(),
          do:
            Repo.query!("SELECT pg_advisory_xact_lock_shared($1, pg_backend_pid())", [
              @bindings_lock
            ]),
          else: Repo.query!("SELECT pg_advisory_xact_lock_shared($1)", [@bindings_lock])

      :ok
    end

    defp per_connection?, do: LockScope.current().per_connection?()
  else
    def lock_bindings(:exclusive) do
      _ = Repo.query!("SELECT pg_advisory_xact_lock($1)", [@bindings_lock])
      :ok
    end

    def lock_bindings(:shared) do
      _ = Repo.query!("SELECT pg_advisory_xact_lock_shared($1)", [@bindings_lock])
      :ok
    end
  end

  @doc """
  The role bindings of `ehos.administrator` at the whole platform, as a query on `RoleBinding`:
  who administers the platform (D-37), for `Ehos.Accounts.last_platform_administrator?/1` to
  narrow to the people who are not disabled.
  """
  @spec platform_administrators() :: Ecto.Query.t()
  def platform_administrators,
    do: from(b in RoleBinding, where: b.role == @administrator and is_nil(b.application_id))
end
