defmodule EhosWeb.JSONComponents do
  @moduledoc """
  A decoded JSON value shown as indented JSON in a frame, its keys, strings and other values each
  in their own colour from the design system's tokens: an event's details in the audit record
  (`EhosWeb.AuditComponents`), and the content of the last report on the License page. Colouring
  a decoded term takes a few lines here, where a highlighting library would bring its own colours.
  """

  use Phoenix.Component

  @doc """
  `value`, a decoded JSON value, as indented JSON in a frame. It wraps, so a long string does not
  widen what holds it.
  """
  attr :id, :string, default: nil
  attr :value, :any, required: true, doc: "a decoded JSON value"
  attr :class, :any, default: nil

  @spec json_block(map()) :: Phoenix.LiveView.Rendered.t()
  def json_block(assigns) do
    ~H"""
    <pre
      id={@id}
      class={[
        "whitespace-pre-wrap [overflow-wrap:anywhere] rounded-md border border-line-faint bg-surface-2",
        "px-4 py-3 font-mono text-[12px] leading-relaxed",
        @class
      ]}
    ><span
      :for={{kind, text} <- json(@value)}
      class={kind && ["json-#{kind}", colour(kind)]}
    >{text}</span></pre>
    """
  end

  # Lime only for numbers, booleans and null: few, and only where a reader looks for them.
  defp colour(:key), do: "text-fg-secondary"
  defp colour(:string), do: "text-fg"
  defp colour(:literal), do: "text-accent-ink"
  defp colour(:punctuation), do: "text-fg-tertiary"

  # Below this many levels a value is shown on one line, so a deep one costs no more than its size.
  @max_depth 8

  @doc false
  # A decoded JSON value as pieces of its indented text, each with its kind, or nil for space.
  @spec json(term()) :: [{atom() | nil, String.t()}]
  def json(value), do: json(value, 0)

  defp json(value, depth) when depth >= @max_depth and (is_map(value) or is_list(value)),
    do: [{:string, Jason.encode!(value)}]

  defp json(map, _depth) when map == %{}, do: [{:punctuation, "{}"}]
  defp json([], _depth), do: [{:punctuation, "[]"}]

  defp json(map, depth) when is_map(map) do
    entries =
      for {key, value} <- Enum.sort_by(map, fn {key, _value} -> to_string(key) end) do
        [{:key, Jason.encode!(to_string(key))}, {:punctuation, ": "} | json(value, depth + 1)]
      end

    nested("{", entries, "}", depth)
  end

  defp json(list, depth) when is_list(list),
    do: nested("[", Enum.map(list, &json(&1, depth + 1)), "]", depth)

  defp json(string, _depth) when is_binary(string), do: [{:string, Jason.encode!(string)}]
  defp json(other, _depth), do: [{:literal, Jason.encode!(other)}]

  defp nested(open, items, close, depth) do
    inner = {nil, "\n" <> String.duplicate("  ", depth + 1)}
    items = Enum.intersperse(items, [{:punctuation, ","}, inner])

    List.flatten([
      {:punctuation, open},
      inner,
      items,
      {nil, "\n" <> String.duplicate("  ", depth)}
    ]) ++
      [{:punctuation, close}]
  end
end
