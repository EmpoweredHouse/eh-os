defmodule EhosWeb.PageController do
  use EhosWeb, :controller

  def home(conn, _params) do
    person = conn.assigns.current_scope && conn.assigns.current_scope.person
    render(conn, :home, navigation: EhosWeb.Navigation.links(person))
  end
end
