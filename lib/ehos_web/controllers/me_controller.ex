defmodule EhosWeb.MeController do
  @moduledoc """
  Answers what a person's terminal reads of its own person, and makes what is the caller's own,
  for a caller `EhosWeb.Plugs.APIAuth` has authenticated; `docs/terminal-api.md` describes each
  call.

  No route needs a capability: each shows or makes only what is the caller's, through the function
  the console uses, so the API is never wider than the page. Their refusals are `APIAuth`'s, which
  records them, a parameter that does not fit, and an agent refused as My roles refuses it: its
  name, or one past a person's 200. An allowed read is not recorded, as on the console. The
  caller's activity comes in pages; the caller's terminals are signed out as their settings do, and
  their assistant sign-ins ended as their AI assistants page does.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4, refuse_changeset: 3, sentence: 1]

  alias Ehos.Agents
  alias Ehos.Deployments
  alias Ehos.Principals
  alias Ehos.RoleBindings
  alias Ehos.SignIn.{AssistantConnections, AssistantSignIns, Terminals}
  alias EhosWeb.AuditRows
  alias EhosWeb.MyAssistantsLive
  alias EhosWeb.MyRolesLive
  alias EhosWeb.PersonLive.Settings

  @doc "The roles bound to the caller and to their agents: what My roles lists."
  @spec roles(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def roles(conn, _params) do
    roles = conn.assigns.current_scope |> RoleBindings.list_own_bindings() |> Enum.map(&role/1)
    json(conn, %{roles: roles})
  end

  @doc """
  Each application × environment where a role is bound to the caller, with the address the
  terminal renews a credential for and calls (D-89), and the capabilities granted there by kind
  (D-73).
  """
  @spec applications(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def applications(conn, _params) do
    applications =
      conn.assigns.current_scope |> Deployments.bound_applications() |> Enum.map(&application/1)

    json(conn, %{applications: applications})
  end

  @doc """
  What was done in the caller's name or their agents', as My activity lists it (D-82), newest
  first, a page at a time, the next one named in a `Link` header.
  """
  @spec activity(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def activity(conn, params) do
    case AuditRows.page(params) do
      {:ok, limit, before} ->
        rows =
          Principals.list_own_events(conn.assigns.current_scope,
            limit: limit,
            before: before
          )

        conn
        |> next_link(params, AuditRows.next(rows, limit))
        |> json(%{events: Enum.map(rows, &AuditRows.row/1)})

      {:error, detail} ->
        refuse(conn, :unprocessable_entity, :invalid, sentence(detail))
    end
  end

  @doc "The caller's agents, by name, as My roles lists them."
  @spec agents(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def agents(conn, _params) do
    agents = conn.assigns.current_scope |> Agents.list_agents() |> Enum.map(&agent/1)
    json(conn, %{agents: agents})
  end

  @doc "The caller's terminals signed in (D-89), newest first, as their settings list them."
  @spec terminals(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def terminals(conn, _params) do
    scope = conn.assigns.current_scope
    json(conn, %{terminals: scope |> Terminals.list(scope.person.id) |> Enum.map(&terminal/1)})
  end

  @doc """
  Signs one of the caller's terminals out, as their settings do, recorded as `sign_in.revoke`.
  A sign-in that is not one of theirs, or has ended, is 404 and not recorded, as by the console.
  A caller disabled after `EhosWeb.Plugs.APIAuth` let them through is answered as it would have
  answered them.
  """
  @spec sign_out_terminal(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def sign_out_terminal(conn, %{"id" => id}) do
    scope = conn.assigns.current_scope

    case Terminals.revoke(scope, scope.person.id, id) do
      :ok ->
        json(conn, %{signed_out: 1})

      {:error, :not_found} ->
        refuse(conn, :not_found, :not_found, Settings.terminal_refusal(:not_found))

      {:error, reason} ->
        not_decided(conn, reason, "EHOS did not sign the terminal out. Try again.")
    end
  end

  @doc "The caller's assistant sign-ins (D-214), newest first, as their AI assistants page has them."
  @spec assistant_sign_ins(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def assistant_sign_ins(conn, _params) do
    scope = conn.assigns.current_scope
    sign_ins = scope |> AssistantSignIns.list(scope.person.id) |> Enum.map(&assistant_sign_in/1)
    json(conn, %{assistant_sign_ins: sign_ins})
  end

  @doc """
  What the caller needs to connect an AI assistant, as their **AI assistants** page shows it
  (D-214, D-215): whether the MCP server runs, the MCP server's address of production and of each
  environment the caller reaches, and the AI assistants the installation lists, each with its
  name in `Ehos.SignIn.KnownAssistants` or `null`.
  """
  @spec assistants(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def assistants(conn, _params) do
    connections = AssistantConnections.for_person(conn.assigns.current_scope)

    json(conn, %{
      mcp_server: connections.mcp_server,
      addresses: connections.addresses,
      assistants: connections.assistants
    })
  end

  @doc """
  Ends one of the caller's assistant sign-ins, as their AI assistants page does, recorded as
  `sign_in.revoke`.
  A sign-in that is not one of theirs, or has ended, is 404 and not recorded, as by the console.
  A caller disabled after `EhosWeb.Plugs.APIAuth` let them through is answered as it would have
  answered them.
  """
  @spec end_assistant_sign_in(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def end_assistant_sign_in(conn, %{"id" => id}) do
    scope = conn.assigns.current_scope

    case AssistantSignIns.revoke(scope, scope.person.id, id) do
      :ok ->
        json(conn, %{ended: 1})

      {:error, :not_found} ->
        refuse(conn, :not_found, :not_found, MyAssistantsLive.assistant_refusal(:not_found))

      {:error, reason} ->
        not_decided(conn, reason, "EHOS did not end the sign-in. Try again.")
    end
  end

  @doc "Creates an agent of the caller's, as My roles does, recorded as `agent.create`."
  @spec create_agent(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create_agent(conn, %{"name" => name}) when is_binary(name) do
    case Agents.create_agent(conn.assigns.current_scope, name) do
      {:ok, agent} ->
        conn |> put_status(:created) |> json(%{agent: agent(agent)})

      {:error, %Ecto.Changeset{} = changeset} ->
        refuse_changeset(conn, :unprocessable_entity, changeset)

      {:error, :too_many_agents} ->
        refuse(conn, :conflict, :too_many_agents, MyRolesLive.refusal(:too_many_agents))

      {:error, :forbidden} ->
        refuse(conn, :forbidden, :forbidden, "Only a person signed in creates an agent.")
    end
  end

  def create_agent(conn, _params),
    do: refuse(conn, :unprocessable_entity, :invalid, "name is required, as text.")

  # #2139: the scope is the caller's own, so `:forbidden` means they were disabled after
  # EhosWeb.Plugs.APIAuth let them through, answered as it would have answered them then
  # (docs/refusals.md). Anything else is a decision that did not finish, which changed nothing.
  defp not_decided(conn, :forbidden, _sentence),
    do:
      refuse(
        conn,
        :unauthorized,
        :disabled,
        "Your account is disabled. Ask someone who manages people to enable it."
      )

  defp not_decided(conn, _reason, sentence),
    do: refuse(conn, :internal_server_error, :temporarily_unavailable, sentence)

  defp next_link(conn, _params, nil), do: conn

  defp next_link(conn, params, cursor) do
    query = params |> Map.take(["limit"]) |> Map.put("after", cursor)
    put_resp_header(conn, "link", ~s(<#{url(~p"/api/v1/me/activity?#{query}")}>; rel="next"))
  end

  defp agent(agent), do: %{id: agent.id, name: agent.name, created_at: agent.inserted_at}

  defp terminal(terminal),
    do: Map.take(terminal, [:id, :signed_in_at, :last_used_at, :ends_at])

  defp assistant_sign_in(sign_in),
    do:
      Map.take(sign_in, [
        :id,
        :client_id,
        :scopes,
        :environment,
        :signed_in_at,
        :last_used_at,
        :ends_at
      ])

  defp role(%{binding: binding} = listed) do
    %{
      role: binding.role,
      held_by: %{kind: listed.kind, name: listed.principal},
      application: binding.application && binding.application.name,
      environment: binding.environment && binding.environment.name,
      gone: listed.gone?,
      beyond_owner: listed.beyond_owner?,
      grant: granted(listed),
      from_template: templated(listed),
      # D-203: when it ends, as My roles shows it; null for one with no end.
      expires_at: binding.expires_at
    }
  end

  # D-161: the environment template whose role entry made the binding, and who set the entry, as
  # My roles says it.
  defp templated(%{from_template: template, granted_by: by}) when is_binary(template),
    do: %{template: template, by: by}

  defp templated(_listed), do: nil

  # D-112 (#798): who gave the person a role through an application, as My roles says; a binding
  # made in the console or by `ehosctl` names no one here.
  defp granted(%{grant: %{rule: rule, through: through}, granted_by: by}),
    do: %{by: by, rule: rule, through: through}

  defp granted(_listed), do: nil

  defp application(bound) do
    %{
      application: bound.application,
      environment: bound.environment,
      audience: bound.audience,
      address: bound.address,
      roles: bound.roles,
      capabilities: Enum.map(bound.capabilities, &Map.take(&1, [:name, :label, :kind]))
    }
  end
end
