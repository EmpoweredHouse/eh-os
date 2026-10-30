defmodule Ehos.Landscape.Names do
  @moduledoc """
  The names a domain's graph document publishes events under and subscribes to (D-132, #725), as
  `EhOsContract.GraphRenderer.Landscape.join/1` matches them: a publication node's name, where a
  `publishes` relation of the document goes to it, or a `subscribed_by` relation comes from it.
  `Ehos.Landscape.keep/2` keeps them beside each document it keeps, and
  `priv/repo/migrations/20261022130000_create_graph_document_names.exs` read those kept before.
  """

  @doc "The names `document` publishes under."
  @spec published(map()) :: MapSet.t(String.t())
  def published(document), do: wire(document, "publishes", "to")

  @doc "The names `document` subscribes to."
  @spec subscribed(map()) :: MapSet.t(String.t())
  def subscribed(document), do: wire(document, "subscribed_by", "from")

  defp wire(document, relation, side) do
    names =
      for %{"id" => id, "name" => name} <- list(document, ["nodes", "publication"]),
          is_binary(name) and name != "",
          into: %{},
          do: {id, name}

    for %{^side => id} <- list(document, ["relations", relation]),
        Map.has_key?(names, id),
        into: MapSet.new(),
        do: names[id]
  end

  defp list(document, path) do
    case get_in(document, path) do
      items when is_list(items) -> items
      _none -> []
    end
  end
end
