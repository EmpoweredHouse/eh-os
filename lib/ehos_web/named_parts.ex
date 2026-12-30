defmodule EhosWeb.NamedParts do
  @moduledoc """
  What a request to EHOS's API names, for the routes where naming nothing has a meaning of its
  own: the two that give a people agreement (D-259), an environment's and an environment
  template's, and the two that add a recipient or a key of one (D-EI).
  """

  @unread %{"body" => "unread"}

  @doc """
  Everything the caller sent but the place in the address, so a misspelt part is refused as
  `:invalid` and not passed over, and the `conn` to answer with.

  A request that names no part can agree to the whole company, or make a key that lives a year. So a
  body that no parser read, for its content type is none EHOS parses or is missing, is named here
  too, by a key that is no part: it must not count as no body. So is a multipart form that names
  nothing, since its parser drops a part that has no name.

  To know, it reads from the connection, whose state is in the `conn` it returns. Answered with
  the earlier one, a connection kept alive would take the next request's first byte for this body.
  """
  @spec given(Plug.Conn.t(), map()) :: {map(), Plug.Conn.t()}
  def given(conn, params) do
    case Map.drop(params, Map.keys(conn.path_params)) do
      named when named == %{} -> if(multipart?(conn), do: {@unread, conn}, else: unread(conn))
      named -> {named, conn}
    end
  end

  defp multipart?(conn) do
    conn
    |> Plug.Conn.get_req_header("content-type")
    |> Enum.any?(&(&1 |> String.downcase() |> String.starts_with?("multipart/")))
  end

  # One byte is enough to know. A body that a parser read is empty here, and so is none.
  defp unread(conn) do
    case Plug.Conn.read_body(conn, length: 1) do
      {:ok, "", conn} -> {%{}, conn}
      {:ok, _body, conn} -> {@unread, conn}
      {:more, _part, conn} -> {@unread, conn}
      {:error, _reason} -> {@unread, conn}
    end
  end
end
