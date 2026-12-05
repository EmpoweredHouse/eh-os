defmodule Ehos.AssistantFixtures do
  @moduledoc """
  Assistant documents, `ehos.assistant/v1` (D-214), as `mix ehos_contract.assistant` writes them,
  for the capabilities a test names, and the manifest's authority form that offers them.
  """

  @doc """
  A document opening each of `capabilities`, `{name, kind}` or `{name, kind, exposure}`, in order,
  under one contract of the domain each name begins with.
  """
  @spec document([{String.t(), String.t()} | {String.t(), String.t(), String.t()}]) :: map()
  def document(capabilities) do
    %{
      "schema" => "ehos.assistant/v1",
      "capabilities" => Enum.map(capabilities, &capability/1),
      "contracts" =>
        capabilities
        |> Enum.map(&contract_id/1)
        |> Enum.uniq()
        |> Enum.map(
          &%{"id" => &1, "context" => "work", "context_label" => "Work", "description" => nil}
        ),
      "processes" => []
    }
  end

  @doc """
  `document/1` for each capability of `capabilities`, `{named, changes}`, its entry as
  `capability/1` writes `named` with each key of `changes` in its place.
  """
  @spec document_with([{tuple(), map()}]) :: map()
  def document_with(capabilities) do
    document = capabilities |> Enum.map(&elem(&1, 0)) |> document()

    %{
      document
      | "capabilities" =>
          Enum.map(capabilities, fn {named, changes} -> Map.merge(capability(named), changes) end)
    }
  end

  @doc "`document/1`, as the bytes a deployment sends."
  @spec bytes([{String.t(), String.t()} | {String.t(), String.t(), String.t()}]) :: binary()
  def bytes(capabilities), do: capabilities |> document() |> Jason.encode!()

  @doc "A manifest's authority form that offers each of `capabilities`, `{name, kind}`."
  @spec offering([{String.t(), String.t()}]) :: map()
  def offering(capabilities) do
    %{
      "capabilities" =>
        for {name, kind} <- capabilities do
          [_domain, declaration] = String.split(name, ".", parts: 2)
          %{"name" => name, kind => declaration, "label" => name, "principals" => ["human"]}
        end,
      "roles" => []
    }
  end

  @doc "One capability of a document, as `document/1` writes it."
  @spec capability({String.t(), String.t()} | {String.t(), String.t(), String.t()}) :: map()
  def capability({name, kind}), do: capability({name, kind, "listed"})

  def capability({name, kind, exposure} = named) do
    [_domain, declaration] = String.split(name, ".", parts: 2)

    base = %{
      "capability" => name,
      "contract" => contract_id(named),
      "kind" => kind,
      "name" => declaration,
      "label" => "Do #{declaration}",
      "description" => nil,
      "guidance" => nil,
      "exposure" => exposure,
      "opened_by" => "contract",
      "confirm" => kind == "command",
      "input" => object(%{"title" => %{"type" => "string", "title" => "Title"}})
    }

    case kind do
      "command" -> Map.put(base, "creates", false)
      "query" -> Map.put(base, "output", object(%{}))
      "record" -> base
    end
  end

  @doc "A closed object schema of `properties`, every one required."
  @spec object(map()) :: map()
  def object(properties),
    do: %{
      "type" => "object",
      "properties" => properties,
      "required" => Map.keys(properties),
      "additionalProperties" => false
    }

  defp contract_id(named) do
    [domain, _declaration] = named |> elem(0) |> String.split(".", parts: 2)
    "#{domain}.work"
  end
end
