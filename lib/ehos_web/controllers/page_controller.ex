defmodule EhosWeb.PageController do
  use EhosWeb, :controller

  @doc "The home page, with the navigation of whoever is signed in."
  @spec home(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def home(conn, _params) do
    person = conn.assigns.current_scope && conn.assigns.current_scope.person
    render(conn, :home, navigation: EhosWeb.Navigation.links(person))
  end
end
