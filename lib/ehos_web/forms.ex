defmodule EhosWeb.Forms do
  @moduledoc """
  The console's forms whose fields no schema holds, built from a schemaless changeset (#1215), so
  `<.input>` shows a refused value under its own field.

  The context still decides: a page hands it what the form gave, and turns a refusal that names a
  field into that field's error here. A refusal of the whole decision stays a flash.
  """

  alias Ecto.Changeset

  # The most text a field keeps, past the longest any decision takes (a promotion's reason, at
  # most 1024 characters, which can be 4 KB).
  @max_bytes 16_384

  @typedoc "Each field of a form and its Ecto type."
  @type types :: %{atom() => Ecto.Type.t()}

  @typedoc "A sentence to show under a field."
  @type error :: {atom(), String.t()}

  @doc """
  The form named `as` with the fields `types`, holding `params` as the person gave them.

  Options:

    * `:errors` — the sentences to show under their fields; the form then shows them.
    * `:drop` — fields whose value the form must not keep, such as a secret's value (D-99). Each
      is emptied, so an error under it still shows.
    * `:max_bytes` — the most text each named field keeps, as `[field: bytes]`, for a field whose
      decision takes more than `max_bytes/0`, such as a whole document. Past it, the field shows
      empty.
  """
  @spec form(types(), map(), keyword()) :: Phoenix.HTML.Form.t()
  def form(types, params, opts) do
    as = Keyword.fetch!(opts, :as)
    errors = Keyword.get(opts, :errors, [])
    # A field with an error, or one dropped, is given as empty if the event did not send it:
    # `<.input>` shows the errors of a field only once the form has sent it.
    params =
      params
      |> stringified(types, Keyword.get(opts, :max_bytes, []))
      |> dropped(Keyword.get(opts, :drop, []))
      |> dropped_unless_given(Keyword.keys(errors))

    {%{}, types}
    |> Changeset.cast(params, Map.keys(types))
    |> with_errors(errors)
    |> Phoenix.Component.to_form(as: as)
  end

  @doc "The most bytes of text a field of a form keeps; past it, the field shows empty."
  @spec max_bytes() :: pos_integer()
  def max_bytes, do: @max_bytes

  @doc """
  The sentences under `field` of `form`, for a group of fields that is not one `<.input>`, such as
  a quota's table.
  """
  @spec errors(Phoenix.HTML.Form.t(), atom()) :: [String.t()]
  def errors(form, field),
    do: Enum.map(form[field].errors, &EhosWeb.CoreComponents.translate_error/1)

  @doc """
  A changeset's error as a sentence, its own bindings (`%{count}`) put in. Nothing else in it is
  read as a binding, and Gettext does not read it: the message may name a key a person sent.
  """
  @spec message({String.t(), keyword()}) :: String.t()
  def message({message, opts}) do
    Regex.replace(~r/%{(\w+)}/, message, fn whole, key ->
      opts |> Enum.find(fn {name, _value} -> Atom.to_string(name) == key end) |> bound(whole)
    end)
  end

  defp bound({_name, value}, _whole) when is_binary(value) or is_number(value) or is_atom(value),
    do: to_string(value)

  defp bound(_none, whole), do: whole

  # Only the form's own fields, by name; anything else a crafted event sends is left out. A text
  # field given something else shows empty, as the decision took it as nothing.
  defp stringified(params, types, max) when is_map(params) do
    for {field, type} <- types,
        Map.has_key?(params, Atom.to_string(field)),
        into: %{} do
      bytes = Keyword.get(max, field, @max_bytes)
      {Atom.to_string(field), given(type, Map.fetch!(params, Atom.to_string(field)), bytes)}
    end
  end

  defp stringified(_params, _types, _max), do: %{}

  # Text past what any field of the console takes is not kept, so a crafted event cannot make a
  # socket hold and send back what it sent.
  defp given(:string, value, max) when is_binary(value) and byte_size(value) <= max, do: value
  defp given(:string, _value, _max), do: ""
  defp given(_type, value, _max), do: value

  defp dropped(params, fields),
    do: Enum.reduce(fields, params, &Map.put(&2, Atom.to_string(&1), ""))

  defp dropped_unless_given(params, fields),
    do: Enum.reduce(fields, params, &Map.put_new(&2, Atom.to_string(&1), ""))

  defp with_errors(changeset, []), do: changeset

  defp with_errors(changeset, errors) do
    errors
    |> Enum.reduce(changeset, fn {field, message}, changeset ->
      # The sentence is a binding, never the message Gettext reads: a refusal may carry text a
      # person sent, such as a quota's key, and `%{...}` in it is shown as it is.
      Changeset.add_error(changeset, field, "%{sentence}",
        sentence: Ehos.Text.cut(message, @max_bytes)
      )
    end)
    |> Map.put(:action, :validate)
  end
end
