defmodule Ehos.Licensing.Feature do
  @moduledoc """
  An Enterprise feature as `Ehos.Licensing.Features` answers it (D-247): the name a license's
  `features` holds, the label a person reads, and the decision record that draws its line.

  Code outside `Ehos.Licensing` never builds one: `Ehos.Licensing` does not export this module,
  so Boundary refuses a struct written there, and eh-os's Credo check refuses one built with
  `struct/2`. A feature reaches `Ehos.Licensing.enabled?/1` only as a direct call of a function of
  `Ehos.Licensing.Features`.

  `parse!/1` reads `priv/licensing/features.json`, which `Ehos.Licensing.Features` reads when it
  compiles.
  """

  @enforce_keys [:name, :label, :record]
  defstruct [:name, :label, :record]

  @typedoc "An Enterprise feature this release knows."
  @opaque t :: %__MODULE__{name: String.t(), label: String.t(), record: String.t()}

  @typedoc "An entry of `priv/licensing/features.json`."
  @type entry :: %{name: String.t(), label: String.t(), record: String.t(), retired: boolean()}

  @file_path "priv/licensing/features.json"
  @fields ["label", "name", "record", "retired"]
  @name ~r/\A[a-z][a-z0-9]*(_[a-z0-9]+)*\z/
  @record ~r/\AD-[0-9]+\z/
  # The functions `Ehos.Licensing.Features` defines besides one for each feature.
  @reserved ["all", "module_info"]

  @doc """
  Reads the list of features: a JSON list of objects, each `name`, `label`, `record` and
  `retired`. Raises `ArgumentError`, naming the file and the entry, when a name is used twice, is
  not in lower snake case or is a function of `Ehos.Licensing.Features`, when a label is empty,
  when a record is not a decision record (`D-n`), or when an entry has other fields.
  """
  @spec parse!(String.t()) :: [entry()]
  def parse!(json) do
    entries =
      case JSON.decode(json) do
        {:ok, list} when is_list(list) -> list
        _other -> refuse("the list of features is not a JSON list of objects")
      end

    parsed = Enum.map(entries, &entry!/1)
    :ok = unique!(parsed)
    parsed
  end

  @doc "The feature of `entry`, for `Ehos.Licensing.Features`."
  @spec new(entry()) :: t()
  def new(%{name: name, label: label, record: record}),
    do: %__MODULE__{name: name, label: label, record: record}

  @doc "The name a license's `features` holds for `feature`."
  @spec name(t()) :: String.t()
  def name(%__MODULE__{name: name}), do: name

  defp entry!(%{"name" => name} = entry) when is_binary(name) do
    cond do
      entry |> Map.keys() |> Enum.sort() != @fields ->
        refuse("#{name} does not hold exactly name, label, record and retired")

      not Regex.match?(@name, name) ->
        refuse("#{name} is not a name in lower snake case")

      name in @reserved ->
        refuse("#{name} is a function of Ehos.Licensing.Features")

      not (is_binary(entry["label"]) and entry["label"] != "") ->
        refuse("#{name} has no label")

      not (is_binary(entry["record"]) and Regex.match?(@record, entry["record"])) ->
        refuse("#{name} does not name a decision record (D-n)")

      not is_boolean(entry["retired"]) ->
        refuse("#{name} says neither true nor false for retired")

      true ->
        %{name: name, label: entry["label"], record: entry["record"], retired: entry["retired"]}
    end
  end

  defp entry!(_entry), do: refuse("the list of features is not a JSON list of objects")

  defp unique!(entries) do
    case entries |> Enum.frequencies_by(& &1.name) |> Enum.find(fn {_name, n} -> n > 1 end) do
      nil -> :ok
      {name, _count} -> refuse("#{name} is listed twice")
    end
  end

  defp refuse(message), do: raise(ArgumentError, "#{@file_path}: #{message}")
end
