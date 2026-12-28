defmodule EhosWeb.Plugs.AnonymousCalls do
  @moduledoc """
  Counts the public requests of a pipeline with `EhosWeb.AnonymousCalls`, in the group the router
  names (D-262):

  - `:pages`, a page of the console, and `:mail`, a form that asks EHOS to mail a link. A browser
    whose cookies hold the token of a session is not counted. EHOS signed both cookies; whether
    the session still lives is not checked here, since that would be the query the limit is there
    to save.
    A page or a form that another site loads inside its own page, as an image or a frame, is
    answered 403 and not counted: the browser says so in `sec-fetch-site` and `sec-fetch-dest`,
    and sends no cookie of EHOS with it. A person in an office who opened that site would
    otherwise use up the count of everybody at the address.
  - `:keys` and `:schemas`, public documents a program reads.

  It needs the session, and runs before the check of a form's CSRF token, so a post without one
  counts too.
  """

  @behaviour Plug

  import Plug.Conn

  alias EhosWeb.{AnonymousCalls, PersonAuth}

  @impl true
  def init(group) when group in [:pages, :mail, :keys, :schemas], do: group

  @impl true
  def call(conn, group) when group in [:pages, :mail] do
    cond do
      PersonAuth.brings_session?(conn) -> conn
      inside_another_site?(conn) -> conn |> send_resp(:forbidden, "") |> halt()
      true -> AnonymousCalls.count(conn, group, :page)
    end
  end

  def call(conn, group), do: AnonymousCalls.count(conn, group, :api)

  # Whether another site's page loads this into itself. A link followed from that site, or from a
  # mail, opens a document of its own. A browser that sends neither header is counted.
  defp inside_another_site?(conn) do
    get_req_header(conn, "sec-fetch-site") == ["cross-site"] and
      get_req_header(conn, "sec-fetch-dest") != ["document"]
  end
end
