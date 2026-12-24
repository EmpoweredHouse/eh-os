defmodule EhosWeb.NamedParts do
  @moduledoc """
  What a request to EHOS's API names of a people agreement (D-259), for the two routes that give
  one: an environment's and an environment template's.
  """

  @doc """
  Everything the caller sent but the place in the address, so a misspelt part is refused as
  `:invalid` and not passed over.

  A request that names no part has a meaning of its own, and can agree to the whole company. So a
  body that no parser read, for its content type is none EHOS parses or is missing, is named here
  too, by a key that is no part: it must not count as no body.
  """
  @spec given(Plug.Conn.t(), map()) :: map()
  def given(conn, params) do
    named = Map.drop(params, Map.keys(conn.path_params))

    if named == %{} and body_unread?(conn), do: %{"body" => "unread"}, else: named
  end

  # One byte is enough to know. A body that a parser read is empty here, and so is none.
  defp body_unread?(conn), do: not match?({:ok, "", _conn}, Plug.Conn.read_body(conn, length: 1))
end
