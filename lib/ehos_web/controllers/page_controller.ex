defmodule EhosWeb.PageController do
  use EhosWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
