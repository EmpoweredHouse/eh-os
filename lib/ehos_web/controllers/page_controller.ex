defmodule EhosWeb.PageController do
  use EhosWeb, :controller

  alias Ehos.Authority
  alias Ehos.Deployments
  alias Ehos.RoleBindings

  @doc """
  The home page, with the navigation of whoever is signed in. Someone who may not open the console
  (D-131) is taken on to an application (D-163): the one the invitation they signed in with was
  made for, while they hold a role there, or else their only one. With none or several, they get
  the page that lists the applications they may open, and nothing of the console.
  """
  @spec home(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def home(conn, _params) do
    person = conn.assigns.current_scope && conn.assigns.current_scope.person

    if person && not Authority.console?(person) do
      landing = get_session(conn, :landing)
      conn = delete_session(conn, :landing)
      applications = applications(conn.assigns.current_scope)

      case landing_in(applications, landing) do
        %{address: address} -> render(conn, :continue, address: address)
        nil -> render(conn, :no_console, applications: applications)
      end
    else
      navigation =
        person |> EhosWeb.Navigation.links() |> EhosWeb.Navigation.mark_active(conn.request_path)

      render(conn, :home, navigation: navigation)
    end
  end

  # D-163: the invitation's application environment, only among those the person holds a role in;
  # else the only one they hold.
  defp landing_in(applications, [application_id, environment_id]) do
    Enum.find(applications, &(&1.target == {application_id, environment_id})) ||
      landing_in(applications, nil)
  end

  defp landing_in([only], _landing), do: only
  defp landing_in(_applications, _landing), do: nil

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
        do: %{
          name: "#{application.name} in #{environment.name}",
          address: address,
          target: {application.id, environment.id}
        }
  end
end
