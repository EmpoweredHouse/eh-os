defmodule Ehos.EiExportFixtures do
  @moduledoc """
  Synthetic export documents, `ehos.ei_export/v1`, of the application `ledger` that
  `test/support/fixtures/manifests/ledger.v2.json` deploys (D-EI).

  The document has a person, `member`, and an entity that is not one, `account`; a view `entries`
  whose rows hold a member's id as a pseudonym, an account's id as it is and a list of closed
  objects; a document view `accounts`, keyed by `account` and titled by its `name`; and a view
  `audit_log` that the compiler of the contracts refuses.
  """

  @doc "A leaf of a field's schema: `type`, its contract type, and any other keywords."
  @spec leaf(String.t() | [String.t()], String.t(), map()) :: map()
  def leaf(type, contract_type, extra \\ %{}),
    do: Map.merge(%{"type" => type, "x-ehos-contract-type" => contract_type}, extra)

  @doc "A field of a view, with `schema`, `exit` and any other keys."
  @spec field(String.t(), map(), String.t(), map()) :: map()
  def field(name, schema, exit \\ "plain", extra \\ %{}),
    do:
      Map.merge(
        %{
          "name" => name,
          "label" => String.capitalize(name),
          "exit" => exit,
          "personal_allowed" => false,
          "schema" => schema
        },
        extra
      )

  @doc "The member's id, a leaf that leaves as a pseudonym of the member."
  @spec member_id() :: map()
  def member_id,
    do:
      leaf("string", "id", %{
        "x-ehos-contract-refers-to" => "member",
        "x-ehos-pseudonym" => "member"
      })

  @doc "A view that leaves, with `fields`, keyed by `key`, and any other keys."
  @spec view(String.t(), [map()], [String.t()], map()) :: map()
  def view(name, fields, key, extra \\ %{}),
    do:
      Map.merge(
        %{
          "name" => name,
          "contract" => "ledger.#{name}",
          "read_model" => name,
          "label" => String.capitalize(name),
          "context" => "ledger",
          "exportable" => true,
          "because" => nil,
          "document" => false,
          "title" => nil,
          "date" => nil,
          "medium" => nil,
          "key" => key,
          "format" => "0123456789ab",
          "fields" => fields
        },
        extra
      )

  @doc "The export document, with `overrides` merged at its top level."
  @spec export_document(map()) :: map()
  def export_document(overrides \\ %{}) do
    Map.merge(
      %{
        "schema" => "ehos.ei_export/v1",
        "application" => "ledger",
        "entities" => [
          %{"name" => "member", "label" => "Member", "person" => true, "subject" => "member"},
          %{"name" => "account", "label" => "Account", "person" => false, "subject" => nil}
        ],
        "views" => [entries(), accounts(), audit_log()],
        "untyped_ids" => [],
        "unit_ids" => []
      },
      overrides
    )
  end

  @doc "The view `entries`."
  @spec entries() :: map()
  def entries do
    view(
      "entries",
      [
        field("entry_id", leaf("integer", "integer")),
        field("member_id", member_id(), "pseudonym"),
        field(
          "account_id",
          leaf(["string", "null"], "id", %{"x-ehos-contract-refers-to" => "account"})
        ),
        field("lines", %{
          "type" => "array",
          "items" => %{
            "type" => "object",
            "properties" => %{
              "amount" => leaf("integer", "integer", %{"minimum" => 0}),
              "kind" => leaf("string", "enum", %{"enum" => ["debit", "credit"]})
            },
            "required" => ["amount", "kind"],
            "additionalProperties" => false
          }
        })
      ],
      ["entry_id"]
    )
  end

  @doc "The document view `accounts`, keyed by `account` and titled by `name`."
  @spec accounts() :: map()
  def accounts do
    view(
      "accounts",
      [
        field("account_id", leaf("string", "id", %{"x-ehos-contract-refers-to" => "account"})),
        field("name", leaf("string", "string", %{"maxLength" => 200}))
      ],
      ["account_id"],
      %{"document" => true, "title" => "name"}
    )
  end

  @doc "The view `audit_log`, refused: it lists no fields, and its title stands for nothing."
  @spec audit_log() :: map()
  def audit_log,
    do:
      view("audit_log", [], ["entry_id"], %{
        "exportable" => false,
        "because" => "refused",
        "document" => true,
        "title" => "entry_id",
        "format" => nil
      })

  @doc "The document's bytes, as an application sends them."
  @spec export_bytes(map()) :: binary()
  def export_bytes(document \\ export_document()), do: Jason.encode!(document)
end
