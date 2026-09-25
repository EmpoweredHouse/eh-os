defmodule EhosWeb.PageController do
  use EhosWeb, :controller

  @doc "The home page, with the navigation of whoever is signed in."
  @spec home(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def home(conn, _params) do
    person = conn.assigns.current_scope && conn.assigns.current_scope.person

    navigation =
      person |> EhosWeb.Navigation.links() |> EhosWeb.Navigation.mark_active(conn.request_path)

    render(conn, :home, navigation: navigation)
  end
end
