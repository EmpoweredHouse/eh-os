defmodule EhosWeb.LiveSocket do
  @moduledoc """
  The socket of the console's live pages, at `/live`, which only a signed-in person opens (D-261):
  the browser's session holds the token of a sign-in that is live. Anyone else is refused before a
  connection or a long-poll session is kept, so a caller without an account holds no memory here.

  A person whom the requirement of a second factor leaves only the page that adds one (D-257) is
  signed in too, and that page connects. Which page opens is each page's own check at its mount.

  It is checked when the connection opens. A sign-out closes the connections of its session
  (`EhosWeb.PersonAuth.disconnect_sessions/1`), and an open page leaves at its session's end.
  """

  use Phoenix.LiveView.Socket

  alias Ehos.Accounts

  @doc """
  Accepts a connection of a signed-in person. Phoenix reads the session only with the page's CSRF
  token. A session that holds no token is refused without a query.
  """
  # LiveView defines its own callbacks without `@impl`, so this one cannot say it either.
  @spec connect(map(), Phoenix.Socket.t(), map()) :: {:ok, Phoenix.Socket.t()} | :error
  def connect(_params, socket, %{session: %{"person_token" => token}}) when is_binary(token),
    do: if(Accounts.live_session?(token), do: {:ok, socket}, else: :error)

  def connect(_params, _socket, _connect_info), do: :error
end
