defmodule EhosWeb.PageController do
  @moduledoc """
  Serves the home page: the console's Home, with what waits for the person and the applications
  they hold a role in (D-223), led by the registration of the installation while it waits for one
  and the person may open the License page, or, for someone who may not open the console, the
  applications they may open (D-131).
  """
  use EhosWeb, :controller

  alias Ehos.Authority
  alias Ehos.Deployments
  alias Ehos.Licensing
  alias Ehos.RoleBindings

  @doc """
  The home page, with the navigation of whoever is signed in. Someone who may not open the console
  (D-131) gets the page that lists the applications they may open, and nothing of the console; just
  after they sign in, they are taken on to an application instead (D-163): the one the invitation
  they signed in with was made for, while they hold a role there, or else their only one.
  """
  @spec home(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def home(conn, _params) do
    person = conn.assigns.current_scope && conn.assigns.current_scope.person
    landing = get_session(conn, :landing)
    # Deleted only when set, so that a visit without one writes no cookie.
    conn = if landing, do: delete_session(conn, :landing), else: conn

    held = Authority.held(person)

    if person && not EhosWeb.Authorize.console?(held),
      do: no_console(conn, landing),
      else: console_home(conn, person, held)
  end

  defp no_console(conn, landing) do
    applications = applications(conn.assigns.current_scope)

    case landing_in(applications, landing) do
      %{address: address} -> render(conn, :continue, address: address)
      nil -> render(conn, :no_console, applications: applications)
    end
  end

  defp console_home(conn, nil, _held), do: render(conn, :home, navigation: [])

  defp console_home(conn, person, held) do
    navigation =
      person
      |> EhosWeb.Navigation.links(held)
      |> EhosWeb.Navigation.mark_active(conn.request_path)

    scope = conn.assigns.current_scope
    home = EhosWeb.Home.read(scope, held)

    render(conn, :home,
      navigation: navigation,
      decisions: home.decisions,
      failures: home.failures,
      ending: home.ending,
      your_applications: home.your_applications,
      applications?: EhosWeb.Authorize.permits?(held, EhosWeb.ApplicationsLive.__authorize__()),
      approver?: EhosWeb.Authorize.permits?(held, EhosWeb.WaitingPromotionsLive.__authorize__()),
      # The License page's own guard, so that the section never leads to a refusal.
      registration_due?:
        EhosWeb.Authorize.permits?(held, EhosWeb.LicenseLive.__authorize__()) and
          Licensing.registration_due?(held)
    )
  end

  # D-163: the invitation's application environment, only among those the person holds a role in;
  # else the only one they hold. Only just after a log-in, which marks the session.
  defp landing_in(applications, [application_id, environment_id]) do
    Enum.find(applications, &(&1.target == {application_id, environment_id})) ||
      landing_in(applications, [])
  end

  defp landing_in([only], []), do: only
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
