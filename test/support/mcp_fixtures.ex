defmodule Ehos.McpFixtures do
  @moduledoc """
  A person's view of an environment, as the `mcp` role reads it from EHOS, and assistant tokens
  shaped as EHOS issues them, for the role's tests (`Ehos.Mcp`). The role reads a token's claims
  only once EHOS has answered for it, so these are not signed.
  """

  @doc "A token whose claims are `claims`, with `aud` and an `exp` 10 minutes ahead by default."
  @spec token(map()) :: String.t()
  def token(claims \\ %{}) do
    claims =
      Map.merge(
        %{
          "aud" => "https://mcp.ehos.test/staging",
          "exp" => System.os_time(:second) + 600,
          "scope" => "ehos.mcp.read",
          "sub" => "person_#{System.unique_integer([:positive])}",
          "client_id" => "mcp-inspector",
          "jti" => Base.url_encode64(:crypto.strong_rand_bytes(9))
        },
        claims
      )

    [%{"alg" => "EdDSA", "typ" => "at+jwt"}, claims]
    |> Enum.map_join(".", &(&1 |> Jason.encode!() |> Base.url_encode64(padding: false)))
    |> Kernel.<>(".c2lnbmF0dXJl")
  end

  @doc "The view of `staging` for a person who holds `capabilities` of the application `billing`."
  @spec view([map()]) :: map()
  def view(capabilities \\ [open_invoices()]) do
    %{
      "environment" => "staging",
      "applications" => [
        %{
          "application" => "billing",
          "environment" => "staging",
          "address" => "https://billing.staging.ehos.test",
          "audience" => "billing/staging",
          "capabilities" => Enum.map(capabilities, & &1["capability"]),
          "document" => %{
            "schema" => "ehos.assistant/v1",
            "capabilities" => capabilities,
            "contracts" => [
              %{
                "id" => "billing.invoices",
                "context" => "invoices",
                "context_label" => "Invoices",
                "description" => "Invoices sent to customers."
              }
            ],
            "processes" => [
              %{
                "id" => "billing.dunning",
                "label" => "Dunning",
                "description" =>
                  "Reminds a customer of an invoice past its due date.\nThen again."
              }
            ]
          }
        }
      ]
    }
  end

  @doc "The query `billing.open_invoices`, which takes a customer and statuses."
  @spec open_invoices() :: map()
  def open_invoices do
    %{
      "capability" => "billing.open_invoices",
      "contract" => "billing.invoices",
      "kind" => "query",
      "name" => "open_invoices",
      "label" => "Open invoices",
      "description" => "The invoices a customer has not paid.",
      "guidance" => "Ask for the customer first.",
      "exposure" => "listed",
      "opened_by" => "contract",
      "confirm" => false,
      "input" => %{
        "type" => "object",
        "additionalProperties" => false,
        "required" => ["customer_id"],
        "properties" => %{
          "customer_id" => %{"type" => "string", "pattern" => "^c-[0-9]+$"},
          "status" => %{"type" => "array", "items" => %{"enum" => ["sent", "late"]}},
          "limit" => %{"type" => "integer"}
        }
      },
      "output" => %{"type" => "object"}
    }
  end

  @doc "The command `billing.send_invoice`."
  @spec send_invoice() :: map()
  def send_invoice do
    %{
      "capability" => "billing.send_invoice",
      "contract" => "billing.invoices",
      "kind" => "command",
      "name" => "send_invoice",
      "label" => "Send an invoice",
      "description" => "Sends an invoice to its customer.",
      "guidance" => nil,
      "exposure" => "listed",
      "opened_by" => "domain",
      "confirm" => true,
      "creates" => false,
      "input" => %{"type" => "object"}
    }
  end

  @doc "The command `billing.issue_invoice`, featured, which creates an invoice and asks no one."
  @spec issue_invoice() :: map()
  def issue_invoice do
    %{
      "capability" => "billing.issue_invoice",
      "contract" => "billing.invoices",
      "kind" => "command",
      "name" => "issue_invoice",
      "label" => "Issue an invoice",
      "description" => "Issues an invoice to a customer.",
      "guidance" => nil,
      "exposure" => "featured",
      "opened_by" => "contract",
      "confirm" => false,
      "creates" => true,
      "input" => %{
        "type" => "object",
        "additionalProperties" => false,
        "required" => ["customer_id"],
        "properties" => %{"customer_id" => %{"$ref" => "#/$defs/customer"}},
        "$defs" => %{"customer" => %{"type" => "string", "pattern" => "^c-[0-9]+$"}}
      }
    }
  end

  @doc "The recording `billing.payment_noted`."
  @spec payment_noted() :: map()
  def payment_noted do
    %{
      "capability" => "billing.payment_noted",
      "contract" => "billing.invoices",
      "kind" => "record",
      "name" => "payment_noted",
      "label" => "Note a payment",
      "description" => "Notes a payment a customer made.",
      "guidance" => nil,
      "exposure" => "listed",
      "opened_by" => "domain",
      "confirm" => false,
      "input" => %{"type" => "object", "properties" => %{"amount" => %{"type" => "integer"}}}
    }
  end
end
