defmodule EhosWeb.MeController do
  @moduledoc """
  What a person's terminal reads of its own person (Stage 7, step 5, #328), for a caller
  `EhosWeb.Plugs.APIAuth` has authenticated; `docs/terminal-api.md` describes each call.

  Neither route needs a capability: each shows only what is the caller's, through the function the
  console uses, so the API is never wider than the page. Their only refusals are `APIAuth`'s, which
  records them; an allowed read is not recorded, as on the console.
  """

  use EhosWeb, :controller

  alias Ehos.Credentials
  alias Ehos.RoleBindings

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
