defmodule EhosWeb.Plugs.AnonymousCalls do
  @moduledoc """
  Counts the public requests of a pipeline with `EhosWeb.AnonymousCalls`, in the group the router
  names (D-262):

  - `:pages`, a page of the console, and `:mail`, a form that asks EHOS to mail a link. A browser
    whose cookies hold the token of a session is not counted. EHOS signed both cookies; whether
    the session still lives is not checked here, since that would be the query the limit is there
    to save.
  - `:keys` and `:schemas`, public documents a program reads.

  It needs the session, and runs before the check of a form's CSRF token, so a post without one
  counts too.
  """

  @behaviour Plug

  alias EhosWeb.{AnonymousCalls, PersonAuth}

  @impl true
  def init(group) when group in [:pages, :mail, :keys, :schemas], do: group

  @impl true
  def call(conn, group) when group in [:pages, :mail] do
    if PersonAuth.brings_session?(conn),
      do: conn,
      else: AnonymousCalls.count(conn, group, :page)
  end

  def call(conn, group), do: AnonymousCalls.count(conn, group, :api)
end
