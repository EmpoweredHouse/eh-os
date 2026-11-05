defmodule EhosWeb.Forms do
  @moduledoc """
  The console's forms whose fields no schema holds, built from a schemaless changeset (#1215), so
  `<.input>` shows a refused value under its own field.

  The context still decides: a page hands it what the form gave, and turns a refusal that names a
  field into that field's error here. A refusal of the whole decision stays a flash.
  """

  alias Ecto.Changeset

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
  """
  @spec form(types(), map(), keyword()) :: Phoenix.HTML.Form.t()
  def form(types, params, opts) do
    as = Keyword.fetch!(opts, :as)
    errors = Keyword.get(opts, :errors, [])
    # A field with an error, or one dropped, is given as empty if the event did not send it:
    # `<.input>` shows the errors of a field only once the form has sent it.
    params =
      params
      |> stringified(types)
      |> dropped(Keyword.get(opts, :drop, []))
      |> dropped_unless_given(Keyword.keys(errors))

    {%{}, types}
    |> Changeset.cast(params, Map.keys(types))
    |> with_errors(errors)
    |> Phoenix.Component.to_form(as: as)
  end

  @doc """
  The sentences under `field` of `form`, for a group of fields that is not one `<.input>`, such as
  a quota's table.
  """
  @spec errors(Phoenix.HTML.Form.t(), atom()) :: [String.t()]
  def errors(form, field),
    do: Enum.map(form[field].errors, &EhosWeb.CoreComponents.translate_error/1)

  # Only the form's own fields, by name; anything else a crafted event sends is left out. A text
  # field given something else shows empty, as the decision took it as nothing.
  defp stringified(params, types) when is_map(params) do
    for {field, type} <- types,
        Map.has_key?(params, Atom.to_string(field)),
        into: %{},
        do: {Atom.to_string(field), given(type, Map.fetch!(params, Atom.to_string(field)))}
  end

  defp stringified(_params, _types), do: %{}

  defp given(:string, value) when not is_binary(value), do: ""
  defp given(_type, value), do: value

  defp dropped(params, fields),
    do: Enum.reduce(fields, params, &Map.put(&2, Atom.to_string(&1), ""))

  defp dropped_unless_given(params, fields),
    do: Enum.reduce(fields, params, &Map.put_new(&2, Atom.to_string(&1), ""))

  defp with_errors(changeset, []), do: changeset

  defp with_errors(changeset, errors) do
    errors
    |> Enum.reduce(changeset, fn {field, message}, changeset ->
      Changeset.add_error(changeset, field, message)
    end)
    |> Map.put(:action, :validate)
  end
end
