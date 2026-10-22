defmodule EhosWeb.PageController do
  use EhosWeb, :controller

  alias Ehos.Authority
  alias Ehos.Deployments
  alias Ehos.RoleBindings

  @doc """
  The home page, with the navigation of whoever is signed in; for someone who may not open the
  console (D-131), the applications they may open and their settings, and nothing of the console.
  """
  @spec home(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def home(conn, _params) do
    person = conn.assigns.current_scope && conn.assigns.current_scope.person

    if person && not Authority.console?(person) do
      render(conn, :no_console, applications: applications(conn.assigns.current_scope))
    else
      navigation =
        person |> EhosWeb.Navigation.links() |> EhosWeb.Navigation.mark_active(conn.request_path)

      render(conn, :home, navigation: navigation)
    end
  end

  # The application environments the person holds a role in that serve pages, with their addresses,
  # as My roles links them (D-82): their own roles, in an application that still has them.
  defp applications(scope) do
    held =
      for %{binding: binding, kind: :person, gone?: false} <-
            RoleBindings.list_own_bindings(scope),
          binding.environment_id,
          not String.starts_with?(binding.role, "ehos."),
          uniq: true,
          do: {binding.application, binding.environment}

    pages = Deployments.pages(Enum.map(held, fn {a, e} -> {a.id, e.id} end))

    for {application, environment} <- held,
        address = Map.get(pages, {application.id, environment.id}),
        do: %{name: "#{application.name} in #{environment.name}", address: address}
  end
end
