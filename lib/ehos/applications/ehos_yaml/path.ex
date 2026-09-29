defmodule Ehos.Applications.EhosYaml.Path do
  @moduledoc false
  # Where a value is in a document: its keys and indexes from the top, written as a reader would
  # look for it, `serves[1].port`. The document itself is the empty path.

  @type t :: [String.t() | non_neg_integer()]

  @max_key 64

  # A key that could be read as more than one, or as nothing (`a.b`, `a[0]`, ``), is written quoted
  # as JSON writes it, in brackets: `["a.b"]`.
  @spec to_string(t()) :: String.t()
  def to_string(path) do
    Enum.reduce(path, "", fn
      index, written when is_integer(index) -> "#{written}[#{index}]"
      key, written -> join(written, key)
    end)
  end

  # A key is cut before it is written, so that a quoted one keeps its closing quote when the path
  # is cut as a whole.
  defp join(written, key) do
    key = Ehos.Text.cut(key, @max_key)

    cond do
      not Regex.match?(~r/\A[A-Za-z_][A-Za-z0-9_-]*\z/, key) ->
        "#{written}[#{Jason.encode!(key)}]"

      written == "" ->
        key

      true ->
        "#{written}.#{key}"
    end
  end

  # A JSON Pointer as a validator writes it (`#/serves/1/port`), read against the document it
  # points into, so that an index into a list is an integer and a key that looks like one is not.
  @spec from_pointer(String.t(), term()) :: t()
  def from_pointer("#" <> pointer, document), do: from_pointer(pointer, document)
  def from_pointer("", _document), do: []

  def from_pointer("/" <> pointer, document) do
    pointer
    |> String.split("/")
    |> Enum.map(&unescape/1)
    |> Enum.map_reduce(document, &segment/2)
    |> elem(0)
  end

  defp segment(token, list) when is_list(list) do
    case Integer.parse(token) do
      {index, ""} -> {index, Enum.at(list, index)}
      _other -> {token, nil}
    end
  end

  defp segment(token, %{} = map), do: {token, Map.get(map, token)}
  defp segment(token, _other), do: {token, nil}

  # RFC 6901: `~1` is `/`, then `~0` is `~`. JSV writes the pointer's `#` without encoding the rest
  # as a URI fragment.
  defp unescape(token), do: token |> String.replace("~1", "/") |> String.replace("~0", "~")
end
