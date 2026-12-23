defmodule Ehos.Mcp.CatalogueTest do
  use ExUnit.Case, async: true

  import Ehos.McpFixtures

  alias Ehos.Mcp.Catalogue

  describe "find" do
    test "lists what the view opens without words, and what holds every word, in any case" do
      view = view([open_invoices(), send_invoice()])

      assert Catalogue.find(view, nil) == %{
               "total" => 3,
               "found" => [
                 %{
                   "application" => "billing",
                   "capability" => "billing.open_invoices",
                   "kind" => "query",
                   "label" => "Open invoices",
                   "description" => "The invoices a customer has not paid."
                 },
                 %{
                   "application" => "billing",
                   "capability" => "billing.send_invoice",
                   "kind" => "command",
                   "label" => "Send an invoice",
                   "description" => "Sends an invoice to its customer."
                 },
                 %{
                   "application" => "billing",
                   "process" => "billing.dunning",
                   "label" => "Dunning",
                   "description" => "Reminds a customer of an invoice past its due date."
                 }
               ]
             }

      assert %{"total" => 1, "found" => [%{"capability" => "billing.open_invoices"}]} =
               Catalogue.find(view, "OPEN  paid")

      assert Catalogue.find(view, "refund") == %{"total" => 0, "found" => []}
    end

    test "returns at most 50, with how many there were" do
      many =
        for n <- 1..60,
            do: %{open_invoices() | "capability" => "billing.q#{n}", "name" => "q#{n}"}

      assert %{"total" => 61, "found" => found} = Catalogue.find(view(many), "")
      assert length(found) == 50
    end
  end

  test "describe gives what the model needs to call a capability, and refuses one not open" do
    assert Catalogue.describe(view(), "billing", "billing.open_invoices") ==
             {:ok,
              %{
                "application" => "billing",
                "capability" => "billing.open_invoices",
                "kind" => "query",
                "label" => "Open invoices",
                "description" => "The invoices a customer has not paid.",
                "guidance" => "Ask for the customer first.",
                "confirm" => false,
                "input" => open_invoices()["input"],
                "output" => %{"type" => "object"}
              }}

    assert Catalogue.describe(view(), "billing", "billing.send_invoice") ==
             {:error,
              "billing has no capability billing.send_invoice open to you. Use find to see what it opens."}

    assert Catalogue.describe(view(), "payroll", "payroll.runs") ==
             {:error, "No application payroll is open to you here. Use find to see what is."}
  end

  test "explain gives a process's or a contract's description" do
    assert Catalogue.explain(view(), "billing", "billing.dunning") ==
             {:ok,
              %{
                "application" => "billing",
                "kind" => "process",
                "id" => "billing.dunning",
                "label" => "Dunning",
                "description" =>
                  "Reminds a customer of an invoice past its due date.\nThen again."
              }}

    assert Catalogue.explain(view(), "billing", "billing.invoices") ==
             {:ok,
              %{
                "application" => "billing",
                "kind" => "contract",
                "id" => "billing.invoices",
                "context" => "invoices",
                "context_label" => "Invoices",
                "description" => "Invoices sent to customers.",
                "capabilities" => ["billing.open_invoices"]
              }}

    assert Catalogue.explain(view(), "billing", "billing.payroll") ==
             {:error,
              "billing has no process or contract billing.payroll open to you. Use find to see what it opens."}
  end

  describe "query" do
    test "sends arguments that hold to the schema as the application reads its query string" do
      arguments = %{"customer_id" => "c-7", "status" => ["sent", "late"], "limit" => 5}

      assert {:ok,
              %{
                address: "https://billing.staging.ehos.test",
                capability: "billing.open_invoices",
                pairs: pairs
              }} =
               Catalogue.query(view(), "billing", "billing.open_invoices", arguments)

      assert Enum.sort(pairs) ==
               [{"customer_id", "c-7"}, {"limit", "5"}, {"status", "late"}, {"status", "sent"}]
    end

    test "refuses arguments the schema refuses, with its reason for the model" do
      for arguments <- [
            %{},
            %{"customer_id" => "c-7\n"},
            %{"customer_id" => "c-7", "status" => ["paid"]},
            %{"customer_id" => "c-7", "other" => 1}
          ] do
        assert {:error, "The arguments do not hold to the capability's input schema: " <> _} =
                 Catalogue.query(
                   view(),
                   "billing",
                   "billing.open_invoices",
                   arguments
                 ),
               inspect(arguments)
      end
    end

    test "sends a long valid list within the default bound on the work of its check" do
      # 100 000 values: a check of about 4,500,000 reductions. It takes 50 milliseconds, but on a
      # busy machine it can pass the default limit of time, so the limit here is a minute.
      long = %{
        "type" => "object",
        "properties" => %{"q" => %{"type" => "array", "items" => %{"pattern" => "^[a-z]+$"}}}
      }

      arguments = %{"q" => List.duplicate("abc", 100_000)}
      view = view([%{send_invoice() | "input" => long}])

      assert Catalogue.command(view, "billing", "billing.send_invoice", arguments, nil,
               milliseconds: 60_000
             ) ==
               {:ok,
                %{
                  address: "https://billing.staging.ehos.test",
                  application: "billing",
                  capability: "billing.send_invoice",
                  kind: :command,
                  label: "Send an invoice",
                  confirm: true,
                  input: arguments,
                  key: nil
                }}
    end

    test "refuses a pattern that scans a long text again from each place, at the default bound" do
      # `\w*\d` over 16 000 letters and no digit: tens of millions of reductions if not stopped.
      # A time limit of a minute, so that only the bound on reductions can stop it.
      scanning = %{
        "type" => "object",
        "properties" => %{"q" => %{"type" => "string", "pattern" => "\\w*\\d"}}
      }

      assert Catalogue.query(
               view([%{open_invoices() | "input" => scanning}]),
               "billing",
               "billing.open_invoices",
               %{"q" => String.duplicate("a", 16_000)},
               milliseconds: 60_000
             ) ==
               {:error, "The arguments took too long to check against the capability's schema."}
    end

    test "refuses arguments whose check lasts longer than its time limit, within its bound" do
      long = %{
        "type" => "object",
        "properties" => %{"q" => %{"type" => "array", "items" => %{"pattern" => "^[a-z]+$"}}}
      }

      # A command: a query takes at most 1,000 values, and refuses more before it checks them.
      assert Catalogue.command(
               view([%{send_invoice() | "input" => long}]),
               "billing",
               "billing.send_invoice",
               %{"q" => List.duplicate("abc", 100_000)},
               nil,
               milliseconds: 1
             ) ==
               {:error, "The arguments took too long to check against the capability's schema."}
    end

    test "refuses arguments whose check takes more work than its bound" do
      # 200 000 values to check, which takes far more than 1,000 reductions.
      slow = %{
        "type" => "object",
        "properties" => %{"q" => %{"type" => "array", "items" => %{"pattern" => "^[a-z]+$"}}}
      }

      # A command: a query takes at most 1,000 values, and refuses more before it checks them.
      assert Catalogue.command(
               view([%{send_invoice() | "input" => slow}]),
               "billing",
               "billing.send_invoice",
               %{"q" => List.duplicate("abc", 200_000)},
               nil,
               reductions: 1_000
             ) ==
               {:error, "The arguments took too long to check against the capability's schema."}
    end

    test "refuses a capability that is not a query, and an argument the query string cannot carry" do
      assert Catalogue.query(
               view([send_invoice()]),
               "billing",
               "billing.send_invoice",
               %{}
             ) ==
               {:error, "billing.send_invoice is a command, not a query."}

      schema = %{"type" => "object"}
      loose = %{open_invoices() | "input" => schema}

      assert Catalogue.query(
               view([loose]),
               "billing",
               "billing.open_invoices",
               %{"filter" => %{"a" => 1}}
             ) ==
               {:error,
                "The argument filter is not a text, a number, a yes or no, or a list of them."}
    end

    test "refuses more values than a query takes" do
      loose = %{open_invoices() | "input" => %{"type" => "object"}}
      arguments = Map.new(1..1_001, &{"a#{&1}", 1})

      # A minute for the check, which on a busy machine can pass the default 2 seconds.
      assert Catalogue.query(
               view([loose]),
               "billing",
               "billing.open_invoices",
               arguments,
               milliseconds: 60_000
             ) ==
               {:error, "A query takes at most 1000 values in its arguments."}

      assert {:ok, %{pairs: pairs}} =
               Catalogue.query(
                 view([loose]),
                 "billing",
                 "billing.open_invoices",
                 %{"a" => Enum.to_list(1..1_000)},
                 milliseconds: 60_000
               )

      assert pairs == Enum.map(1..1_000, &{"a", Integer.to_string(&1)})
    end
  end

  describe "command" do
    test "answers a command or a recording with what the role sends, and whether the person confirms it" do
      view = view([send_invoice(), payment_noted()])

      assert Catalogue.command(view, "billing", "billing.send_invoice", %{}, nil) ==
               {:ok,
                %{
                  address: "https://billing.staging.ehos.test",
                  application: "billing",
                  capability: "billing.send_invoice",
                  kind: :command,
                  label: "Send an invoice",
                  confirm: true,
                  input: %{},
                  key: nil
                }}

      assert {:ok, %{kind: :record, confirm: false, key: "k-1"}} =
               Catalogue.command(view, "billing", "billing.payment_noted", %{}, "k-1")
    end

    test "refuses a query, and an idempotency key the engine does not take" do
      view = view([open_invoices(), send_invoice()])

      assert Catalogue.command(view, "billing", "billing.open_invoices", %{}, nil) ==
               {:error,
                "billing.open_invoices is a query, not a command or a recording. Use query for it."}

      for key <- ["", "with space", String.duplicate("k", 256), "zażółć"] do
        assert Catalogue.command(view, "billing", "billing.send_invoice", %{}, key) ==
                 {:error,
                  "The idempotency_key is not correct. Send 1 to 255 printable ASCII characters, with no spaces."}
      end
    end
  end

  describe "featured" do
    test "takes the featured capabilities whose tool name a client takes, by application and name" do
      long = String.duplicate("a", 120)

      capabilities = [
        %{issue_invoice() | "capability" => "billing.zeta"},
        issue_invoice(),
        %{issue_invoice() | "capability" => "billing.#{long}"},
        send_invoice()
      ]

      assert view(capabilities) |> Catalogue.featured() |> Enum.map(& &1.name) == [
               "billing__billing.issue_invoice",
               "billing__billing.zeta"
             ]
    end
  end
end
