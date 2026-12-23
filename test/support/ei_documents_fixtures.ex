defmodule Ehos.Ei.DocumentsFixtures do
  @moduledoc """
  A synthetic document view for the `ei` role's tests of a read of documents: its entry in an
  export document, as the governance plane gives it, the titles its references can show, and the
  pages an application answers for it. Its fields have one of each thing a document shows: a key
  that is a reference, a title, an enum with a labelled and an unlabelled member, a reference that
  can show a title, one that cannot, a reference to a person, and a list of marked ids.
  """

  alias Ehos.Ei.ViewsFixtures

  @format "sha256:7a1e3c90"

  @doc "The view's format in force."
  @spec format() :: String.t()
  def format, do: @format

  @doc "The document view's object in the export document, with a field EHOS could not read pruned."
  @spec entry() :: map()
  def entry do
    %{
      "name" => "products",
      "label" => "Products",
      "exportable" => true,
      "document" => true,
      "title" => "name",
      "key" => ["product_id"],
      "format" => @format,
      "fields" => [
        field("product_id", "Product", %{
          "type" => "string",
          "x-ehos-contract-type" => "id",
          "x-ehos-contract-refers-to" => "product"
        }),
        field("name", "Name", %{
          "type" => "string",
          "maxLength" => 200,
          "x-ehos-contract-type" => "string"
        }),
        field("state", "State", %{
          "type" => "string",
          "enum" => ["open", "closed"],
          "x-ehos-contract-type" => "enum",
          "x-ehos-contract-enum-labels" => %{"open" => "Open"}
        }),
        field("supplier_id", "Supplier", %{
          "type" => ["string", "null"],
          "pattern" => "^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$",
          "x-ehos-contract-type" => "id",
          "x-ehos-contract-refers-to" => "supplier"
        }),
        field("warehouse_id", "Warehouse", %{
          "type" => "integer",
          "x-ehos-contract-type" => "id",
          "x-ehos-contract-refers-to" => "warehouse"
        }),
        field(
          "owner_id",
          "Owner",
          %{
            "type" => "string",
            "x-ehos-contract-type" => "id",
            "x-ehos-contract-refers-to" => "planner",
            "x-ehos-pseudonym" => "ehos.person"
          },
          "pseudonym"
        ),
        field(
          "machines",
          "Machines",
          %{
            "type" => "array",
            "items" => %{
              "type" => "string",
              "x-ehos-contract-type" => "id",
              "x-ehos-pseudonym" => "machine"
            }
          },
          "pseudonym"
        )
      ]
    }
  end

  @doc "The fields the governance plane pruned from `entry/0`."
  @spec dropped() :: [String.t()]
  def dropped, do: ["note"]

  @doc """
  The titles the governance plane names for the view's references: a supplier's, the title field
  of a document view keyed by suppliers. A warehouse has none, and a planner is a person.
  """
  @spec titles() :: %{String.t() => map()}
  def titles,
    do: %{
      "supplier" => %{"type" => "string", "maxLength" => 120, "x-ehos-contract-type" => "string"}
    }

  @doc "A document as the application sends it, for the product `id`, with the pruned field."
  @spec document(String.t()) :: map()
  def document(id) do
    %{
      "key" => [id],
      "title" => "Kraft liner 140 g",
      "label" => "Products",
      "attributes" => [
        attribute("product_id", "Product", "id", id),
        attribute("name", "Name", "string", "Kraft liner 140 g"),
        attribute("state", "State", "enum", "Open"),
        attribute("supplier_id", "Supplier", "id", "Northern Pulp"),
        attribute("warehouse_id", "Warehouse", "id", 12),
        attribute("owner_id", "Owner", "id", "person-1"),
        attribute("machines", "Machines", "list", ["corrugator-2"]),
        attribute("note", "Note", "string", "kept in the application")
      ]
    }
  end

  @doc "The document `document/1` gives, as the role answers it to the recipient in generation 1."
  @spec answered(String.t()) :: map()
  def answered(id) do
    %{
      key: [id],
      title: "Kraft liner 140 g",
      label: "Products",
      attributes: [
        shown("product_id", "Product", "id", id),
        shown("name", "Name", "string", "Kraft liner 140 g"),
        shown("state", "State", "enum", "Open"),
        shown("supplier_id", "Supplier", "id", "Northern Pulp"),
        shown("warehouse_id", "Warehouse", "id", 12),
        shown("owner_id", "Owner", "id", ViewsFixtures.pseudonym(1, "ehos/person", "person-1")),
        shown("machines", "Machines", "list", [
          ViewsFixtures.pseudonym(1, "production/paper-mill/machine", "corrugator-2")
        ])
      ]
    }
  end

  @doc "A page of the application, with `documents`, and `members` put over its own."
  @spec page([map()], map()) :: map()
  def page(documents, members \\ %{}),
    do: Map.merge(%{"format" => @format, "documents" => documents, "next" => nil}, members)

  @doc "`document`'s attribute of `field`, changed by `change`."
  @spec attribute_changed(map(), String.t(), (map() -> map())) :: map()
  def attribute_changed(document, field, change) do
    Map.update!(document, "attributes", fn attributes ->
      Enum.map(attributes, &if(&1["field"] == field, do: change.(&1), else: &1))
    end)
  end

  defp field(name, label, schema, exit \\ "plain"),
    do: %{
      "name" => name,
      "label" => label,
      "exit" => exit,
      "personal_allowed" => false,
      "schema" => schema
    }

  defp attribute(field, label, type, value),
    do: %{"field" => field, "label" => label, "type" => type, "value" => value}

  defp shown(field, label, type, value),
    do: %{field: field, label: label, type: type, value: value}
end
