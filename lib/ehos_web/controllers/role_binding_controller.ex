defmodule EhosWeb.RoleBindingController do
  @moduledoc """
  Lists, makes and removes role bindings through EHOS's API, for a caller `EhosWeb.Plugs.APIAuth`
  has authenticated. Each call goes through the function the Role bindings page calls, which
  authorizes, decides and records (D-31), so the API is never wider than the console;
  `docs/role-bindings-api.md` describes each one.

  A principal and a binding are named by their ids, which the listings give; an application and an
  environment by their names. A change asks for `ehos.role_binding.manage` before it looks up any
  name or id the caller gave. A refusal answers `{"error", "message"}` with `docs/refusals.md`'s
  code and the page's own sentence (`EhosWeb.BindingsLive.refusal/2`).
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4]

  alias Ehos.Authority
  alias Ehos.RoleBindings
  alias EhosWeb.BindingsLive

  @doc "`GET /api/v1/role-bindings`: the role bindings the caller may manage."
  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, _params) do
    scope = conn.assigns.current_scope

    with :ok <- RoleBindings.may_read(scope),
         {:ok, bindings} <- RoleBindings.list_bindings(scope) do
      json(conn, %{role_bindings: Enum.map(bindings, &listed/1)})
    else
      {:error, :forbidden} -> unreadable(conn)
    end
  end

  @doc """
  The platform roles, as the Role bindings page describes them: what each is for, the roles it
  includes, where it may be bound, and each capability it grants. They are code, the same in every
  installation, so any caller may read them.
  """
  @spec roles(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def roles(conn, _params) do
    catalogue = Map.new(Authority.catalogue(), &{&1.name, &1.description})

    roles =
      for {role, capabilities} <- Enum.sort(Authority.roles()) do
        %{
          name: role,
          description: Authority.role_description(role),
          includes: Authority.included_roles(role),
          platform_only: Authority.platform_only?(role),
          production_only: Authority.production_only?(role),
          environment_only: Authority.environment_only?(role),
          capabilities:
            for(c <- capabilities, do: %{name: c, description: Map.fetch!(catalogue, c)})
        }
      end

    json(conn, %{roles: roles})
  end

  @doc "Whom a binding may name, as the Role bindings page's form offers them."
  @spec principals(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def principals(conn, _params) do
    case RoleBindings.principals(conn.assigns.current_scope) do
      {:ok, principals} -> json(conn, %{principals: Enum.map(principals, &principal/1)})
      {:error, :forbidden} -> unreadable(conn)
    end
  end

  @doc """
  `POST /api/v1/role-bindings`: binds a role to a principal. A role binding of `ehos.data_reader`
  or `ehos.data_writer` in a production environment also takes `duration`, in seconds, and
  `reason`, which the decision checks as they were sent (D-203).
  """
  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, params) do
    with {:ok, principal, role, application, environment} <- given(params),
         {:ok, binding} <-
           RoleBindings.bind_named(
             conn.assigns.current_scope,
             principal,
             role,
             application,
             environment,
             %{duration: params["duration"], reason: params["reason"]}
           ) do
      conn |> put_status(:created) |> json(%{role_binding: made(binding)})
    else
      {:error, :invalid, message} -> refuse(conn, :unprocessable_entity, :invalid, message)
      {:error, reason} -> refused(conn, reason, params["role"])
    end
  end

  @doc "`DELETE /api/v1/role-bindings/:id`: removes a role binding."
  @spec delete(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def delete(conn, %{"id" => id}) do
    case RoleBindings.unbind(conn.assigns.current_scope, id) do
      {:ok, binding} -> json(conn, %{role_binding: %{id: binding.id, role: binding.role}})
      {:error, reason} -> refused(conn, reason, nil)
    end
  end

  # The fields a binding is made of, each text; an environment only with its application.
  defp given(params) do
    with {:ok, principal} <- text(params, "principal", required: true),
         {:ok, role} <- text(params, "role", required: true),
         {:ok, application} <- text(params, "application", required: false),
         {:ok, environment} <- text(params, "environment", required: false) do
      if environment && is_nil(application),
        do: {:error, :invalid, "environment is given only with application."},
        else: {:ok, principal, role, application, environment}
    end
  end

  defp text(params, field, required: required) do
    case Map.get(params, field) do
      value when is_binary(value) and value != "" -> {:ok, value}
      nil when not required -> {:ok, nil}
      nil -> {:error, :invalid, "#{field} is required."}
      _other -> {:error, :invalid, "#{field} must be text."}
    end
  end

  defp listed(%{binding: binding} = listed) do
    %{
      id: binding.id,
      role: binding.role,
      held_by: %{id: binding.principal_id, kind: listed.kind, name: listed.principal},
      application: binding.application && binding.application.name,
      environment: binding.environment && binding.environment.name,
      gone: listed.gone?,
      beyond_owner: listed.beyond_owner?,
      included_by: including(listed.included_by),
      granted_by: listed.granted_by,
      rule: listed.grant && listed.grant.rule,
      through: listed.grant && listed.grant.through,
      from_template: listed.from_template,
      expires_at: binding.expires_at,
      reason: binding.reason
    }
  end

  # The role binding of the same principal whose role includes this one where it holds.
  defp including(nil), do: nil

  defp including(binding) do
    %{
      id: binding.id,
      role: binding.role,
      application: binding.application && binding.application.name,
      environment: binding.environment && binding.environment.name
    }
  end

  # The fields docs/role-bindings-api.md names, whatever else the listing holds.
  defp principal(%{kind: :person} = person), do: Map.take(person, [:id, :kind, :email])
  defp principal(%{kind: :agent} = agent), do: Map.take(agent, [:id, :kind, :name, :owner])

  # D-47: a binding of someone who has not joined ends their sign-in links, and says how many.
  defp made(binding) do
    %{
      id: binding.id,
      role: binding.role,
      principal: binding.principal_id,
      sign_in_links_ended: binding.sign_in_links_ended,
      expires_at: binding.expires_at,
      reason: binding.reason
    }
  end

  defp unreadable(conn),
    do:
      refuse(
        conn,
        :forbidden,
        :forbidden,
        "You cannot read the role bindings. Ask a person who manages role bindings for a " <>
          "role that grants ehos.role_binding.manage."
      )

  # `unknown_principal` is a credential's code in docs/refusals.md, which a terminal answers by
  # signing in again; a binding naming nobody is `not_found`, said for an id rather than a choice.
  defp refused(conn, :unknown_principal, _role),
    do: refuse(conn, :not_found, :not_found, "No person or agent has that id.")

  # D-203: the API takes a duration in seconds, where the page offers hours.
  defp refused(conn, :invalid_duration, _role),
    do:
      refuse(
        conn,
        :unprocessable_entity,
        :invalid_duration,
        "The duration is not valid. Give a whole number of seconds from 3600 (1 hour) to " <>
          "#{RoleBindings.production_durations().max_duration}, the longest time the " <>
          "installation allows."
      )

  defp refused(conn, reason, role),
    do: refuse(conn, status(reason), reason, BindingsLive.refusal(reason, role))

  # docs/refusals.md's kinds, as statuses.
  defp status(reason) when reason in [:forbidden, :escalation, :beyond_owner], do: :forbidden
  defp status(reason) when reason in [:not_found, :unknown_scope], do: :not_found

  defp status(reason)
       when reason in [
              :unknown_role,
              :platform_only,
              :production_only,
              :environment_only,
              :needs_environment,
              :wrong_application,
              :reason_required,
              :invalid_reason,
              :invalid_duration,
              :not_expiring
            ],
       do: :unprocessable_entity

  defp status(_conflict), do: :conflict
end
