defmodule Ehos.Ei.ViewsFixtures do
  @moduledoc """
  A synthetic view for the `ei` role's tests of a read of rows: its entry in an export document,
  as the governance plane gives it, and the pages an application answers for it. Its fields have
  a pseudonym in each place one can sit: an integer id, an EHOS person, a list and an object.
  """

  alias Ehos.Ei.Pseudonyms

  @recipient "0f8e6c1a-5b7d-4e2f-9a31-6c2d8e4b7f10"
  @master String.duplicate("p", 32)
  @format "sha256:5d0b8f0c"

  @doc "The recipient's id the tests read for."
  @spec recipient() :: String.t()
  def recipient, do: @recipient

  @doc "The installation's pseudonym key of the tests."
  @spec master() :: binary()
  def master, do: @master

  @doc "The view's format in force."
  @spec format() :: String.t()
  def format, do: @format

  @doc "The view's object in the export document, with a field EHOS could not read pruned."
  @spec entry() :: map()
  def entry do
    %{
      "name" => "plan_lines",
      "label" => "Plan lines",
      "exportable" => true,
      "document" => false,
      "key" => ["line_id"],
      "format" => @format,
      "fields" => [
        field("line_id", %{
          "type" => "integer",
          "format" => "int64",
          "x-ehos-contract-type" => "id",
          "x-ehos-pseudonym" => "untyped:id"
        }),
        field("planner_id", %{
          "type" => ["string", "null"],
          "x-ehos-contract-type" => "id",
          "x-ehos-contract-refers-to" => "planner",
          "x-ehos-pseudonym" => "ehos.person"
        }),
        field("due_on", %{
          "type" => "string",
          "format" => "date",
          "x-ehos-contract-type" => "date"
        }),
        field("rolls", %{"type" => "integer", "minimum" => 0, "x-ehos-contract-type" => "integer"}),
        field("machines", %{
          "type" => "array",
          "x-ehos-contract-type" => "list",
          "items" => %{
            "type" => "string",
            "x-ehos-contract-type" => "id",
            "x-ehos-pseudonym" => "machine"
          }
        }),
        field("parameters", %{
          "type" => "object",
          "x-ehos-contract-type" => "composite",
          "additionalProperties" => false,
          "required" => ["width_mm", "operator"],
          "properties" => %{
            "width_mm" => %{"type" => "integer", "x-ehos-contract-type" => "integer"},
            "operator" => %{
              "type" => "string",
              "x-ehos-contract-type" => "id",
              "x-ehos-pseudonym" => "operator"
            }
          }
        })
      ]
    }
  end

  @doc "The fields the governance plane pruned from `entry/0`."
  @spec dropped() :: [String.t()]
  def dropped, do: ["note"]

  @doc "A row as the application sends it, with `line_id` `id` and the pruned field."
  @spec row(integer()) :: map()
  def row(id) do
    %{
      "key" => [id],
      "values" => %{
        "line_id" => id,
        "planner_id" => "person-#{id}",
        "due_on" => "2027-01-08",
        "rolls" => 12,
        "machines" => ["corrugator-2"],
        "parameters" => %{"width_mm" => 1_400, "operator" => "op-7"},
        "note" => "kept in the application"
      }
    }
  end

  @doc "The row `row/1` gives, as the role answers it to the recipient in `generation`."
  @spec answered(integer(), pos_integer()) :: map()
  def answered(id, generation \\ 1) do
    line = pseudonym(generation, "production/paper-mill/untyped:id", id)

    %{
      key: [line],
      values: %{
        "line_id" => line,
        "planner_id" => pseudonym(generation, "ehos/person", "person-#{id}"),
        "due_on" => "2027-01-08",
        "rolls" => 12,
        "machines" => [pseudonym(generation, "production/paper-mill/machine", "corrugator-2")],
        "parameters" => %{
          "width_mm" => 1_400,
          "operator" => pseudonym(generation, "production/paper-mill/operator", "op-7")
        }
      }
    }
  end

  @doc "The pseudonym of `id` in `domain` for the tests' recipient in `generation`."
  @spec pseudonym(pos_integer(), String.t(), String.t() | integer()) :: String.t()
  def pseudonym(generation, domain, id) do
    @master
    |> Pseudonyms.key(@recipient, generation)
    |> Pseudonyms.pseudonym(generation, domain, id)
  end

  @doc "A page of the application, with `rows`, and `members` put over its own."
  @spec page([map()], map()) :: map()
  def page(rows, members \\ %{}) do
    Map.merge(
      %{
        "format" => @format,
        "rows" => rows,
        "removed" => [],
        "read_at" => "2026-12-22T02:00:03.902114Z",
        "next" => nil
      },
      members
    )
  end

  @doc "What the call to the application answers (`Ehos.Ei.Applications`): its body as text."
  @spec sent({:ok, pos_integer(), term()} | {:error, atom()}) ::
          {:ok, pos_integer(), binary()} | {:error, atom()}
  def sent({:ok, status, body}), do: {:ok, status, Jason.encode!(body)}
  def sent({:error, reason}), do: {:error, reason}

  defp field(name, schema), do: %{"name" => name, "label" => name, "schema" => schema}
end
