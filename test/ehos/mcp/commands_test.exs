defmodule Ehos.Mcp.CommandsTest do
  # D-214, step 7 of assistants-through-mcp.md (#2143): commands and recordings through the role,
  # the person's confirmation, featured tools and the rate limit, as an assistant reaches them,
  # with EHOS and the applications mocked. Not async, as Ehos.Mcp.EndpointTest: phantom_mcp runs
  # a request in the listener's own process, so the mocks are global.
  use Ehos.DataCase, async: false

  import Ehos.Mcp.EndpointClient
  import Ehos.McpFixtures
  import Hammox

  alias Ehos.Mcp.{ApplicationsMock, Checks, GovernanceMock}

  setup :set_mox_global
  setup :verify_on_exit!

  @both "ehos.mcp.read ehos.mcp.write"
  @address "https://billing.staging.ehos.test"
  @read_tools ["describe", "explain", "find", "query"]
  @asks %{"elicitation" => %{}}

  setup do
    key = :crypto.strong_rand_bytes(64)
    stub(Ehos.Mcp.RequestStateKeyMock, :read, fn -> key end)
    start_endpoint()
  end

  describe "command" do
    test "is listed, and may be called, only under the write scope", c do
      read = token()
      write = token(%{"scope" => @both})
      stub(GovernanceMock, :view, fn _settings, _token -> {:ok, view([payment_noted()])} end)

      assert names(c, read) == @read_tools
      assert names(c, write) == ["command" | @read_tools]

      # A recording under the read scope alone: the role has no tool to send it with, and the
      # engine refuses one sent with a credential exchanged under it (Ehos.SignIn.AssistantExchangeTest).
      refused = mcp(c, "/staging", read, recording())
      assert %{"error" => %{"code" => -32_602}} = response(refused)
    end

    test "sends a recording, and a command with a key made from the model's idempotency key, with the person's credential",
         c do
      token = token(%{"scope" => @both})
      stub(GovernanceMock, :view, fn _settings, ^token -> {:ok, view(billing())} end)
      expect_exchange(token)
      test = self()

      expect(ApplicationsMock, :command, fn _settings,
                                            @address,
                                            :record,
                                            "billing.payment_noted",
                                            %{"amount" => 5},
                                            nil,
                                            "the-credential" ->
        {:ok, 200, %{"positions" => [7]}}
      end)

      expect(ApplicationsMock, :command, fn _settings,
                                            @address,
                                            :command,
                                            "billing.issue_invoice",
                                            %{"customer_id" => "c-7"},
                                            key,
                                            "the-credential" ->
        send(test, {:key, key})
        {:ok, 200, %{"identity" => "i-1"}}
      end)

      assert c |> mcp("/staging", token, recording()) |> text() == %{"positions" => [7]}

      assert c |> mcp("/staging", token, invoice("invoice-c-7-1")) |> text() ==
               %{"identity" => "i-1"}

      assert_received {:key, key}
      assert key =~ ~r/\Amcp-[A-Za-z0-9_-]{43}\z/
    end

    test "a command whose answer is larger than the MCP server reads is said to have been sent",
         c do
      token = token(%{"scope" => @both})
      stub(GovernanceMock, :view, fn _settings, ^token -> {:ok, view(billing())} end)
      expect_exchange(token)

      expect(ApplicationsMock, :command, fn _settings,
                                            @address,
                                            :record,
                                            _capability,
                                            _input,
                                            _key,
                                            _credential ->
        {:error, :too_large}
      end)

      assert c |> mcp("/staging", token, recording()) |> tool_error() ==
               "The application took the recording, and answered with more than 256 KiB, " <>
                 "which the MCP server does not read. Do not send it again."
    end

    # #2147: the engine compares a key with the contract and the command type, not the input.
    test "binds the model's idempotency key to the person and the input, so a key used again with another input is a new command",
         c do
      token = token(%{"scope" => @both})
      other = token(%{"scope" => @both})
      stub(GovernanceMock, :view, fn _settings, _token -> {:ok, view(billing())} end)

      stub(GovernanceMock, :exchange, fn _settings, _token, @address ->
        {:ok, %{token: "the-credential", expires_in: 600}}
      end)

      test = self()

      expect(ApplicationsMock, :command, 4, fn _settings,
                                               @address,
                                               :command,
                                               "billing.issue_invoice",
                                               %{"customer_id" => customer},
                                               key,
                                               "the-credential" ->
        send(test, {:key, customer, key})
        {:ok, 200, %{"identity" => "i-1"}}
      end)

      for {person, customer} <- [{token, "c-7"}, {token, "c-7"}, {token, "c-8"}, {other, "c-7"}] do
        call = invoice("invoice-1", customer)
        assert c |> mcp("/staging", person, call) |> text() == %{"identity" => "i-1"}
      end

      assert_received {:key, "c-7", first}
      assert_received {:key, "c-7", ^first}
      assert_received {:key, "c-8", another_input}
      assert_received {:key, "c-7", another_person}

      assert Enum.uniq([first, another_input, another_person]) == [
               first,
               another_input,
               another_person
             ]
    end

    test "refuses a command that creates something without an idempotency key, and the application's refusal returns to the model",
         c do
      token = token(%{"scope" => @both})
      stub(GovernanceMock, :view, fn _settings, ^token -> {:ok, view(billing())} end)
      expect_exchange(token)

      expect(ApplicationsMock, :command, fn _settings,
                                            _address,
                                            _kind,
                                            _capability,
                                            _input,
                                            _key,
                                            _credential ->
        {:ok, 409, %{"error" => "idempotency_key_reused"}}
      end)

      assert c |> mcp("/staging", token, invoice(nil)) |> tool_error() ==
               "billing.issue_invoice creates something, so it needs an idempotency_key. " <>
                 "Make a key, and send the same key again if you send this command again."

      assert c |> mcp("/staging", token, invoice("invoice-c-7-1")) |> tool_error() ==
               ~s(The application refused the command \(409\): {"error":"idempotency_key_reused"})
    end

    test "one that asks for confirmation answers input_required, and is sent once the person accepts",
         c do
      token = token(%{"scope" => @both})
      stub(GovernanceMock, :view, fn _settings, ^token -> {:ok, view(billing())} end)
      expect_exchange(token)

      test = self()

      # A command without a key of its own gets one with the question, so the engine takes it
      # once however often the client sends the same answer.
      expect(ApplicationsMock, :command, 2, fn _settings,
                                               @address,
                                               :command,
                                               "billing.send_invoice",
                                               %{"invoice_id" => "i-1"},
                                               key,
                                               "the-credential" ->
        send(test, {:key, key})
        {:ok, 200, %{"positions" => [8]}}
      end)

      asked = c |> mcp("/staging", token, send_invoice_call(%{}, @asks)) |> result()

      assert %{
               "resultType" => "input_required",
               "requestState" => state,
               "inputRequests" => %{
                 "elicitation" => %{
                   "method" => "elicitation/create",
                   "params" => %{"message" => message}
                 }
               }
             } = asked

      assert message ==
               ~s(Send the command "Send an invoice" \(billing.send_invoice\) to billing in staging?\n) <>
                 ~s({\n  "invoice_id": "i-1"\n})

      answered = mcp(c, "/staging", token, send_invoice_call(accepted(state), @asks))
      assert text(answered) == %{"positions" => [8]}
      assert_received {:key, key}
      assert key =~ ~r/\Amcp-[A-Za-z0-9_-]{43}\z/

      # #2146: a new question for the same call gets the same key, so the engine takes it once.
      assert %{"requestState" => again} =
               c |> mcp("/staging", token, send_invoice_call(%{}, @asks)) |> result()

      assert c |> mcp("/staging", token, send_invoice_call(accepted(again), @asks)) |> text() ==
               %{"positions" => [8]}

      assert_received {:key, ^key}
    end

    # #2146: the engine remembers only an accepted key, so a refused call could be taken later.
    test "sends one answer to a question once, though the application refused it", c do
      token = token(%{"scope" => @both})
      stub(GovernanceMock, :view, fn _settings, ^token -> {:ok, view(billing())} end)
      expect_exchange(token)

      expect(ApplicationsMock, :command, fn _settings,
                                            @address,
                                            :command,
                                            "billing.send_invoice",
                                            _input,
                                            _key,
                                            "the-credential" ->
        {:ok, 422, %{"error" => "rejected"}}
      end)

      assert %{"requestState" => state} =
               c |> mcp("/staging", token, send_invoice_call(%{}, @asks)) |> result()

      assert c
             |> mcp("/staging", token, send_invoice_call(accepted(state), @asks))
             |> tool_error() ==
               ~s(The application refused the command \(422\): {"error":"rejected"})

      assert c
             |> mcp("/staging", token, send_invoice_call(accepted(state), @asks))
             |> tool_error() ==
               ~s(EHOS sent an answer to this question about "Send an invoice" already. ) <>
                 "To send the command again, call it again, and the person confirms it again."
    end

    test "an answer that is not an acceptance with confirmed true sends nothing, whatever the arguments say",
         c do
      token = token(%{"scope" => @both})
      stub(GovernanceMock, :view, fn _settings, ^token -> {:ok, view(billing())} end)

      assert %{"requestState" => state} =
               c |> mcp("/staging", token, send_invoice_call(%{}, @asks)) |> result()

      answers = [
        %{"action" => "decline", "content" => %{"confirmed" => true}},
        %{"action" => "accept", "content" => %{"confirmed" => false}},
        %{"action" => "accept", "content" => %{"confirmed" => "true"}}
      ]

      for answer <- answers do
        params = %{"requestState" => state, "inputResponses" => %{"elicitation" => answer}}

        assert c |> mcp("/staging", token, send_invoice_call(params, @asks)) |> tool_error() ==
                 ~s(The person did not confirm "Send an invoice". EHOS did not send this answer.)
      end
    end

    test "a confirmation given more than 10 minutes after the question sends nothing", c do
      token = token(%{"scope" => @both})
      stub(GovernanceMock, :view, fn _settings, ^token -> {:ok, view(billing())} end)
      asked_at = ~U[2026-12-04 10:00:00.000Z]
      stub(Ehos.ClockMock, :utc_now, fn -> asked_at end)

      assert %{"requestState" => state} =
               c |> mcp("/staging", token, send_invoice_call(%{}, @asks)) |> result()

      stub(Ehos.ClockMock, :utc_now, fn -> DateTime.add(asked_at, 10 * 60 + 1, :second) end)

      assert c
             |> mcp("/staging", token, send_invoice_call(accepted(state), @asks))
             |> tool_error() ==
               ~s(The person confirmed "Send an invoice" more than 10 minutes after the question. ) <>
                 "EHOS did not send this answer. If it sent an earlier answer to the same question, " <>
                 "check that the application did not take it before you call the command again."
    end

    test "shows the person a character they may not see in the input as its code", c do
      token = token(%{"scope" => @both})
      stub(GovernanceMock, :view, fn _settings, ^token -> {:ok, view(billing())} end)

      call =
        call(
          "command",
          %{
            "application" => "billing",
            "capability" => "billing.send_invoice",
            "arguments" => %{
              "iban" => "PL61\u202E0001\u200B",
              "payee" => "Ada\uFE00 \u3164Lovelace\u115F",
              "note" => "Paid ❤\uFE0F",
              "\uFE0Fkey" => "\uFE0Fadmin\n\uFE0Fb",
              "plane" => "\u{E010}0 \u{E0100}"
            }
          },
          %{},
          @asks
        )

      assert %{"inputRequests" => %{"elicitation" => %{"params" => %{"message" => message}}}} =
               c |> mcp("/staging", token, call) |> result()

      assert message =~ ~s("iban": "PL61\\u202E0001\\u200B")
      # D-220: a variation selector and a Hangul filler too; U+FE0F after a character draws it.
      assert message =~ ~s("payee": "Ada\\uFE00 \\u3164Lovelace\\u115F")
      assert message =~ ~s("note": "Paid ❤\uFE0F")
      # After a quote or an escape it starts a value or follows a line feed, and draws nothing.
      assert message =~ ~s("\\uFE0Fkey": "\\uFE0Fadmin\\n\\uFE0Fb")
      # Past U+FFFF as a surrogate pair, so that five digits do not read as four and a character.
      assert message =~ ~s("plane": "\\uE0100 \\uDB40\\uDD00")
    end

    test "one whose input is too large to show the person is not asked, and sends nothing", c do
      token = token(%{"scope" => @both})
      stub(GovernanceMock, :view, fn _settings, ^token -> {:ok, view(billing())} end)

      call =
        call(
          "command",
          %{
            "application" => "billing",
            "capability" => "billing.send_invoice",
            "arguments" => %{"note" => String.duplicate("a", 8_000)}
          },
          %{},
          @asks
        )

      assert c |> mcp("/staging", token, call) |> tool_error() ==
               ~s(The input of "Send an invoice" is too large to show the person for a confirmation. ) <>
                 "EHOS sent nothing."
    end

    test "one the person declines, or a client that cannot ask them, sends nothing", c do
      token = token(%{"scope" => @both})
      stub(GovernanceMock, :view, fn _settings, ^token -> {:ok, view(billing())} end)

      assert %{"requestState" => state} =
               c |> mcp("/staging", token, send_invoice_call(%{}, @asks)) |> result()

      declined = %{
        "requestState" => state,
        "inputResponses" => %{"elicitation" => %{"action" => "decline"}}
      }

      assert c |> mcp("/staging", token, send_invoice_call(declined, @asks)) |> tool_error() ==
               ~s(The person did not confirm "Send an invoice". EHOS did not send this answer.)

      assert c |> mcp("/staging", token, send_invoice_call(%{}, %{})) |> tool_error() ==
               ~s("Send an invoice" needs a confirmation from the person, ) <>
                 "and this client cannot ask for one. EHOS sent nothing."
    end

    test "a confirmation made for one person sends nothing for another", c do
      token = token(%{"scope" => @both})
      other = token(%{"scope" => @both})
      stub(GovernanceMock, :view, fn _settings, _token -> {:ok, view(billing())} end)

      assert %{"requestState" => state} =
               c |> mcp("/staging", token, send_invoice_call(%{}, @asks)) |> result()

      replayed = mcp(c, "/staging", other, send_invoice_call(accepted(state), @asks))

      assert %{"error" => %{"data" => %{"requestState" => "Invalid request state"}}} =
               response(replayed)
    end

    test "is refused while two of the person's checks run, and a confirmed one says it was not sent",
         c do
      token = token(%{"scope" => @both, "sub" => "person-busy"})
      stub(GovernanceMock, :view, fn _settings, ^token -> {:ok, view(billing())} end)

      assert %{"requestState" => state} =
               c |> mcp("/staging", token, send_invoice_call(%{}, @asks)) |> result()

      holders = for _ <- 1..2, do: hold_check(c.checks, "person-busy")

      assert c |> mcp("/staging", token, send_invoice_call(%{}, @asks)) |> tool_error() ==
               Checks.refusal()

      assert c
             |> mcp("/staging", token, send_invoice_call(accepted(state), @asks))
             |> tool_error() ==
               Checks.refusal() <>
                 " EHOS did not send this answer. If it sent an earlier answer to the same question, " <>
                 "check that the application did not take it before you call the command again."

      Enum.each(holders, &send(&1, :release))
    end

    test "a capability whose kind changed after the person confirmed it sends nothing", c do
      token = token(%{"scope" => @both})
      recording = Map.merge(send_invoice(), %{"kind" => "record"}) |> Map.delete("creates")

      expect(GovernanceMock, :view, 2, fn _settings, ^token -> {:ok, view(billing())} end)
      expect(GovernanceMock, :view, fn _settings, ^token -> {:ok, view([recording])} end)

      assert %{"requestState" => state} =
               c |> mcp("/staging", token, send_invoice_call(%{}, @asks)) |> result()

      assert c
             |> mcp("/staging", token, send_invoice_call(accepted(state), @asks))
             |> tool_error() ==
               "billing.send_invoice is a recording now, and the person confirmed a command. " <>
                 "EHOS did not send this answer. If it sent an earlier answer to the same question, " <>
                 "check that the application did not take it before you call the command again."
    end

    test "a capability hidden while an assistant is connected is refused, though the person had confirmed it",
         c do
      token = token(%{"scope" => @both})

      # Once to check the token, once for the call that asks; then the deployment hides it.
      expect(GovernanceMock, :view, 2, fn _settings, ^token -> {:ok, view(billing())} end)
      expect(GovernanceMock, :view, fn _settings, ^token -> {:ok, view([payment_noted()])} end)
      expect(GovernanceMock, :view, fn _settings, ^token -> {:ok, view([payment_noted()])} end)

      assert %{"requestState" => state} =
               c |> mcp("/staging", token, send_invoice_call(%{}, @asks)) |> result()

      refused = mcp(c, "/staging", token, send_invoice_call(accepted(state), @asks))

      assert tool_error(refused) ==
               "billing has no capability billing.send_invoice open to you. Use find to see what it opens."

      assert c |> mcp("/staging", token, send_invoice_call(%{}, @asks)) |> tool_error() ==
               "billing has no capability billing.send_invoice open to you. Use find to see what it opens."
    end
  end

  # #2149: the input schemas say additionalProperties false, which phantom_mcp does not check.
  describe "a built-in tool" do
    test "refuses an argument its input schema does not name, and sends nothing", c do
      token = token(%{"scope" => @both})
      stub(GovernanceMock, :view, fn _settings, ^token -> {:ok, view(billing())} end)

      calls = %{
        "find" => {%{"text" => "invoice"}, "text"},
        "describe" =>
          {%{"application" => "billing", "capability" => "billing.open_invoices"},
           "application and capability"},
        "explain" => {%{"application" => "billing", "id" => "billing"}, "application and id"},
        "query" =>
          {%{"application" => "billing", "capability" => "billing.open_invoices"},
           "application, arguments and capability"},
        "command" =>
          {%{"application" => "billing", "capability" => "billing.payment_noted"},
           "application, arguments, capability and idempotency_key"}
      }

      for {name, {arguments, taken}} <- calls do
        given = Map.merge(arguments, %{"environment" => "production", "as" => "someone"})

        assert c |> mcp("/staging", token, call(name, given)) |> tool_error() ==
                 "#{name} takes only #{taken}, not as, environment."
      end
    end
  end

  describe "a featured capability" do
    test "is a tool of its own, run as command runs it", c do
      token = token(%{"scope" => @both})
      stub(GovernanceMock, :view, fn _settings, ^token -> {:ok, view(billing())} end)
      expect_exchange(token)

      expect(ApplicationsMock, :command, fn _settings,
                                            @address,
                                            :command,
                                            "billing.issue_invoice",
                                            %{"customer_id" => "c-7"},
                                            "mcp-" <> _key,
                                            "the-credential" ->
        {:ok, 200, %{"identity" => "i-2"}}
      end)

      tools = c |> mcp("/staging", token, list_tools()) |> result() |> Map.fetch!("tools")
      assert %{"billing__billing.issue_invoice" => tool} = Map.new(tools, &{&1["name"], &1})

      assert tool == %{
               "name" => "billing__billing.issue_invoice",
               "title" => "Issue an invoice",
               "description" => "Issue an invoice. Issues an invoice to a customer.",
               "inputSchema" => %{
                 "type" => "object",
                 "properties" => %{
                   "arguments" => Map.delete(issue_invoice()["input"], "$defs"),
                   "idempotency_key" => %{
                     "type" => "string",
                     "description" =>
                       "A key of your own for this command, the same in each retry. A new key sends the same input again.",
                     "minLength" => 1,
                     "maxLength" => 255
                   }
                 },
                 "required" => ["idempotency_key"],
                 "additionalProperties" => false,
                 "$defs" => issue_invoice()["input"]["$defs"]
               },
               "annotations" => %{"readOnlyHint" => false, "destructiveHint" => true}
             }

      call =
        call("billing__billing.issue_invoice", %{
          "arguments" => %{"customer_id" => "c-7"},
          "idempotency_key" => "invoice-c-7-2"
        })

      assert c |> mcp("/staging", token, call) |> text() == %{"identity" => "i-2"}

      wrong = call("billing__billing.issue_invoice", %{"customer_id" => "c-7"})

      assert c |> mcp("/staging", token, wrong) |> tool_error() ==
               "billing__billing.issue_invoice takes only arguments and idempotency_key, not customer_id."

      # Past 32 keys, a map's keys come in no order: the message names them in order all the same.
      names = Enum.map(1..33, &"k#{String.pad_leading(Integer.to_string(&1), 2, "0")}")
      many = call("billing__billing.issue_invoice", Map.new(names, &{&1, 1}))

      assert c |> mcp("/staging", token, many) |> tool_error() ==
               "billing__billing.issue_invoice takes only arguments and idempotency_key, not " <>
                 Enum.join(names, ", ") <> "."
    end

    test "answers a call it cannot run with a message the model reads", c do
      token = token(%{"scope" => @both})
      stub(GovernanceMock, :view, fn _settings, ^token -> {:ok, view(billing())} end)

      not_object = call("billing__billing.issue_invoice", ["c-7"])

      assert c |> mcp("/staging", token, not_object) |> tool_error() ==
               "The arguments of billing__billing.issue_invoice must be an object."

      gone = call("billing__billing.cancel_invoice", %{})

      assert c |> mcp("/staging", token, gone) |> tool_error() ==
               "billing__billing.cancel_invoice is not a tool open to you here. " <>
                 "Use find to see what is open to you."
    end

    test "that changes something without creating it takes an idempotency key it does not require",
         c do
      token = token(%{"scope" => @both})
      featured = Map.put(send_invoice(), "exposure", "featured")
      stub(GovernanceMock, :view, fn _settings, ^token -> {:ok, view([featured])} end)

      tools = c |> mcp("/staging", token, list_tools()) |> result() |> Map.fetch!("tools")

      assert %{"billing__billing.send_invoice" => %{"inputSchema" => schema}} =
               Map.new(tools, &{&1["name"], &1})

      assert Map.keys(schema["properties"]) == ["arguments", "idempotency_key"]
      assert schema["required"] == []
    end

    test "keeps the definitions its input names, under either keyword", c do
      token = token(%{"scope" => @both})

      input = %{
        "type" => "object",
        "properties" => %{"customer_id" => %{"$ref" => "#/definitions/customer"}},
        "definitions" => %{"customer" => %{"type" => "string"}}
      }

      capability = Map.put(issue_invoice(), "input", input)
      stub(GovernanceMock, :view, fn _settings, ^token -> {:ok, view([capability])} end)

      tools = c |> mcp("/staging", token, list_tools()) |> result() |> Map.fetch!("tools")

      assert %{"billing__billing.issue_invoice" => %{"inputSchema" => schema}} =
               Map.new(tools, &{&1["name"], &1})

      assert schema["definitions"] == input["definitions"]
      assert schema["properties"]["arguments"] == Map.delete(input, "definitions")
    end

    test "that is a command is not listed under the read scope", c do
      token = token()
      stub(GovernanceMock, :view, fn _settings, ^token -> {:ok, view(billing())} end)

      assert names(c, token) == @read_tools
    end

    test "tools/list returns at most 25 tools for a person who holds more than 25 featured capabilities",
         c do
      token = token(%{"scope" => @both})
      stub(GovernanceMock, :view, fn _settings, ^token -> {:ok, featured_view(15)} end)

      names = names(c, token)

      featured =
        for application <- ["app-a", "app-b"],
            n <- 10..24,
            do: "#{application}__#{application}.query_#{n}"

      assert length(names) == 25
      assert names == Enum.sort(["command" | @read_tools] ++ Enum.take(featured, 20))
    end
  end

  describe "the rate limit" do
    test "refuses the 121st call a person makes through one client in a minute, and counts another client apart",
         c do
      token = token()
      person = claims(token)["sub"]
      stub(GovernanceMock, :view, fn _settings, _token -> {:ok, view()} end)

      for _call <- 1..120,
          do: assert(%{"total" => 1} = c |> mcp("/staging", token, find()) |> text())

      assert c |> mcp("/staging", token, find()) |> tool_error() =~
               ~r/\AYou sent more than 120 calls in 1 minute through this connector\. Try again in [0-9]+ seconds\.\z/

      other = token(%{"sub" => person, "client_id" => "https://assistant.example/client"})
      assert %{"total" => 1} = c |> mcp("/staging", other, find()) |> text()
    end

    test "refuses the 31st command or recording sent in a minute, and lets queries through", c do
      token = token(%{"scope" => @both})
      stub(GovernanceMock, :view, fn _settings, ^token -> {:ok, view(billing())} end)
      expect_exchange(token)

      expect(ApplicationsMock, :command, 30, fn _settings,
                                                _address,
                                                :record,
                                                _capability,
                                                _input,
                                                nil,
                                                _credential ->
        {:ok, 200, %{"positions" => [1]}}
      end)

      for _call <- 1..30,
          do: assert(c |> mcp("/staging", token, recording()) |> text() == %{"positions" => [1]})

      assert c |> mcp("/staging", token, recording()) |> tool_error() =~
               ~r/\AYou sent more than 30 commands and recordings in 1 minute through this connector\. Try again in [0-9]+ seconds\.\z/

      # Queries are not commands: they count only against the calls' limit.
      assert %{"total" => _found} =
               c |> mcp("/staging", token, call("find", %{"text" => "billing"})) |> text()
    end

    test "takes its limits from the role's start options" do
      c = start_endpoint(rate: [calls: 2, commands: 1])
      token = token()
      stub(GovernanceMock, :view, fn _settings, ^token -> {:ok, view()} end)

      assert %{"total" => 1} = c |> mcp("/staging", token, find()) |> text()
      assert %{"total" => 1} = c |> mcp("/staging", token, find()) |> text()

      assert c |> mcp("/staging", token, find()) |> tool_error() =~
               "You sent more than 2 calls in 1 minute"
    end
  end

  defp names(c, token) do
    c
    |> mcp("/staging", token, list_tools())
    |> result()
    |> Map.fetch!("tools")
    |> Enum.map(& &1["name"])
    |> Enum.sort()
  end

  defp billing, do: [open_invoices(), send_invoice(), issue_invoice(), payment_noted()]

  defp find, do: call("find", %{"text" => "invoices"})

  defp recording do
    call("command", %{
      "application" => "billing",
      "capability" => "billing.payment_noted",
      "arguments" => %{"amount" => 5}
    })
  end

  defp invoice(key, customer \\ "c-7") do
    arguments = %{
      "application" => "billing",
      "capability" => "billing.issue_invoice",
      "arguments" => %{"customer_id" => customer}
    }

    call("command", if(key, do: Map.put(arguments, "idempotency_key", key), else: arguments))
  end

  defp send_invoice_call(params, capabilities) do
    call(
      "command",
      %{
        "application" => "billing",
        "capability" => "billing.send_invoice",
        "arguments" => %{"invoice_id" => "i-1"}
      },
      params,
      capabilities
    )
  end

  defp accepted(state) do
    %{
      "requestState" => state,
      "inputResponses" => %{
        "elicitation" => %{"action" => "accept", "content" => %{"confirmed" => true}}
      }
    }
  end

  # Two applications, each featuring `count` queries: more than the 20 a person sees.
  defp featured_view(count) do
    applications =
      for name <- ["app-b", "app-a"] do
        capabilities =
          for n <- 10..(10 + count - 1) do
            open_invoices()
            |> Map.merge(%{"capability" => "#{name}.query_#{n}", "exposure" => "featured"})
          end

        %{
          "application" => name,
          "environment" => "staging",
          "address" => "https://#{name}.staging.ehos.test",
          "audience" => "#{name}/staging",
          "capabilities" => Enum.map(capabilities, & &1["capability"]),
          "document" => %{
            "schema" => "ehos.assistant/v1",
            "capabilities" => capabilities,
            "contracts" => [],
            "processes" => []
          }
        }
      end

    %{"environment" => "staging", "applications" => applications}
  end

  defp claims(token) do
    {:ok, claims} = Ehos.Mcp.Access.claims(token)
    claims
  end

  defp expect_exchange(token) do
    expect(GovernanceMock, :exchange, fn _settings, ^token, @address ->
      {:ok, %{token: "the-credential", expires_in: 600}}
    end)
  end
end
