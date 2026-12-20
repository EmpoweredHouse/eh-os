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

  @typedoc """
  An Enterprise feature this release knows. Opaque to code outside `Ehos.Licensing`, which
  Boundary and eh-os's Credo check hold; not `@opaque`, since `Ehos.Licensing` matches on it.
  """
  @type t :: %__MODULE__{name: String.t(), label: String.t(), record: String.t()}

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

  @doc "The feature of `entry`, for `Ehos.Licensing.Features`; `retired` is not kept."
  @spec new(%{
          required(:name) => String.t(),
          required(:label) => String.t(),
          required(:record) => String.t(),
          optional(:retired) => boolean()
        }) :: t()
  def new(%{name: name, label: label, record: record}),
    do: %__MODULE__{name: name, label: label, record: record}

  @doc "The name a license's `features` holds for `feature`."
  @spec name(t()) :: String.t()
  def name(%__MODULE__{name: name}), do: name

  @doc """
  The name of the function of `Ehos.Licensing.Features` that answers `feature`. Called only while
  that module compiles, from the release's own file.
  """
  @spec function(t()) :: atom()
  # sobelow_skip ["DOS.StringToAtom"]
  # The names come from priv/licensing/features.json when Ehos.Licensing.Features compiles, each
  # checked by parse!/1: no input of a running node reaches it.
  def function(%__MODULE__{name: name}), do: String.to_atom(name)

  defp entry!(%{"name" => name} = entry) when is_binary(name) do
    case Enum.find(rules(), fn {holds?, _message} -> not holds?.(entry) end) do
      nil ->
        %{name: name, label: entry["label"], record: entry["record"], retired: entry["retired"]}

      {_holds?, message} ->
        refuse("#{name} #{message}")
    end
  end

  defp entry!(_entry), do: refuse("the list of features is not a JSON list of objects")

  # Each rule of an entry, in the order it is checked, with what the refusal says.
  defp rules do
    [
      {&(&1 |> Map.keys() |> Enum.sort() == @fields),
       "does not hold exactly name, label, record and retired"},
      {&Regex.match?(@name, &1["name"]), "is not a name in lower snake case"},
      {&(&1["name"] not in @reserved), "is a function of Ehos.Licensing.Features"},
      {&(is_binary(&1["label"]) and &1["label"] != ""), "has no label"},
      {&(is_binary(&1["record"]) and Regex.match?(@record, &1["record"])),
       "does not name a decision record (D-n)"},
      {&is_boolean(&1["retired"]), "says neither true nor false for retired"}
    ]
  end

  defp unique!(entries) do
    case entries |> Enum.frequencies_by(& &1.name) |> Enum.find(fn {_name, n} -> n > 1 end) do
      nil -> :ok
      {name, _count} -> refuse("#{name} is listed twice")
    end
  end

  @spec refuse(String.t()) :: no_return()
  defp refuse(message), do: raise(ArgumentError, "#{@file_path}: #{message}")
end
