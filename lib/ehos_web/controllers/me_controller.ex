defmodule EhosWeb.MeController do
  @moduledoc """
  What a person's terminal reads of its own person (Stage 7, step 5, #328), for a caller
  `EhosWeb.Plugs.APIAuth` has authenticated; `docs/terminal-api.md` describes each call.

  No route needs a capability: each shows or makes only what is the caller's, through the function
  the console uses, so the API is never wider than the page. Their refusals are `APIAuth`'s, which
  records them, a parameter that does not fit, and an agent refused as My roles refuses it: its
  name, or one past a person's 200 (#344). An allowed read is not recorded, as on the console.
  Step 10 (#343) adds the caller's activity, in pages, and their agents.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4, refuse_changeset: 3, sentence: 1]

  alias Ehos.Agents
  alias Ehos.Audit
  alias Ehos.Credentials
  alias Ehos.RoleBindings
  alias EhosWeb.AuditRows
  alias EhosWeb.MyRolesLive

  @doc "The roles bound to the caller and to their agents: what My roles lists."
  def roles(conn, _params) do
    roles = conn.assigns.current_scope |> RoleBindings.list_own_bindings() |> Enum.map(&role/1)
    json(conn, %{roles: roles})
  end

  @doc """
  Each application × environment where a role is bound to the caller, with the address the
  terminal renews a credential for and calls (D-89), and the capabilities granted there by kind
  (D-73).
  """
  def applications(conn, _params) do
    applications =
      conn.assigns.current_scope |> Credentials.bound_applications() |> Enum.map(&application/1)

    json(conn, %{applications: applications})
  end

  @doc """
  What was done in the caller's name or their agents', as My activity lists it (D-82), newest
  first, a page at a time, the next one named in a `Link` header.
  """
  def activity(conn, params) do
    case AuditRows.page(params) do
      {:ok, limit, before} ->
        rows =
          Audit.list_own_events(conn.assigns.current_scope, limit: limit, before: before)

        conn
        |> next_link(params, AuditRows.next(rows, limit))
        |> json(%{events: Enum.map(rows, &AuditRows.row/1)})

      {:error, detail} ->
        refuse(conn, :unprocessable_entity, :invalid, sentence(detail))
    end
  end

  @doc "The caller's agents, by name, as My roles lists them."
  def agents(conn, _params) do
    agents = conn.assigns.current_scope |> Agents.list_agents() |> Enum.map(&agent/1)
    json(conn, %{agents: agents})
  end

  @doc "Creates an agent of the caller's, as My roles does, recorded as `agent.create`."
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

  defp next_link(conn, _params, nil), do: conn

  defp next_link(conn, params, cursor) do
    query = params |> Map.take(["limit"]) |> Map.put("after", cursor)
    put_resp_header(conn, "link", ~s(<#{url(~p"/api/v1/me/activity?#{query}")}>; rel="next"))
  end

  defp agent(agent), do: %{id: agent.id, name: agent.name, created_at: agent.inserted_at}

  defp role(%{binding: binding} = listed) do
    %{
      role: binding.role,
      held_by: %{kind: listed.kind, name: listed.principal},
      application: binding.application && binding.application.name,
      environment: binding.environment && binding.environment.name,
      gone: listed.gone?,
      beyond_owner: listed.beyond_owner?
    }
  end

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
