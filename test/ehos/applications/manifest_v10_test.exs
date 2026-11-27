defmodule Ehos.Applications.ManifestV10Test do
  # D-41: a manifest names the integration events its application publishes and subscribes to,
  # and both are authority.
  use ExUnit.Case, async: true

  alias Ehos.Applications
  alias Ehos.Applications.Manifest
  alias Ehos.Applications.Manifest.{Offers, Publication, Subscription, Subscriptions}

  @moduletag evidence: "D-41"

  @fixture "test/support/fixtures/manifests/ledger.v2.json"

  @published %{
    "name" => "ledger.entry_recorded.v1",
    "fields" => [
      %{"name" => "recorded_at", "type" => "timestamp"},
      %{"name" => "entry_id", "type" => "id"}
    ],
    "idempotent_on" => ["entry_id"]
  }

  @subscribed %{
    "name" => "billing.invoice_issued.v1",
    "consumers" => ["ledger.entries:inbox:invoice_issued"]
  }

  defp v10, do: Map.put(fixture(), "schema", "ehos.manifest/v10")
  defp fixture, do: @fixture |> File.read!() |> Jason.decode!()

  defp events(document, publishes, subscribes) do
    document
    |> put_in(["offers", "publishes"], publishes)
    |> put_in(["needs", "subscribes"], subscribes)
  end

  defp parse(document), do: document |> Jason.encode!() |> Manifest.parse()

  defp parsed(document) do
    assert {:ok, parsed} = parse(document)
    parsed
  end

  defp refused(document) do
    assert {:error, reasons} = parse(document)
    reasons
  end

  describe "a manifest that publishes and subscribes" do
    test "is valid, and its canonical form sorts the events, their fields and their consumers" do
      second = %{
        "name" => "ledger.entry_flagged.v2",
        "fields" => [%{"name" => "entry_id", "type" => "id"}]
      }

      consumers = [
        "ledger.entries:inbox:invoice_issued",
        "ledger.audit:inbox:invoice_issued"
      ]

      parsed =
        parsed(events(v10(), [@published, second], [%{@subscribed | "consumers" => consumers}]))

      canonical = Jason.decode!(parsed.canonical)

      assert canonical["offers"]["publishes"] == [
               %{
                 "name" => "ledger.entry_flagged.v2",
                 "fields" => [%{"name" => "entry_id", "type" => "id"}]
               },
               %{
                 "name" => "ledger.entry_recorded.v1",
                 "fields" => [
                   %{"name" => "entry_id", "type" => "id"},
                   %{"name" => "recorded_at", "type" => "timestamp"}
                 ],
                 "idempotent_on" => ["entry_id"]
               }
             ]

      assert canonical["needs"]["subscribes"] == [
               %{
                 "name" => "billing.invoice_issued.v1",
                 "consumers" => [
                   "ledger.audit:inbox:invoice_issued",
                   "ledger.entries:inbox:invoice_issued"
                 ]
               }
             ]
    end

    test "has each publication whole in its authority form, and each subscription by its name" do
      parsed = parsed(events(v10(), [@published], [@subscribed]))

      assert parsed.authority == %{
               "application" => "ledger",
               "capabilities" => parsed(fixture()).authority["capabilities"],
               "roles" => parsed(fixture()).authority["roles"],
               "publishes" => [
                 %{
                   "name" => "ledger.entry_recorded.v1",
                   "fields" => [
                     %{"name" => "entry_id", "type" => "id"},
                     %{"name" => "recorded_at", "type" => "timestamp"}
                   ],
                   "idempotent_on" => ["entry_id"]
                 }
               ],
               "needs" => %{"subscribes" => ["billing.invoice_issued.v1"]}
             }

      assert Manifest.authority_form(Jason.decode!(parsed.canonical)) == parsed.authority
    end

    test "the order the document writes them in makes no new version" do
      reordered = %{@published | "fields" => Enum.reverse(@published["fields"])}

      assert parsed(events(v10(), [reordered], [@subscribed])).digest ==
               parsed(events(v10(), [@published], [@subscribed])).digest
    end
  end

  describe "the authority digest" do
    test "moves with a publication, a field, a type, idempotent_on or a subscription added" do
      base = parsed(events(v10(), [@published], [@subscribed]))

      field = %{"name" => "amount", "type" => "decimal"}

      changes = [
        events(v10(), [@published, %{@published | "name" => "ledger.entry_recorded.v2"}], [
          @subscribed
        ]),
        events(v10(), [%{@published | "fields" => [field | @published["fields"]]}], [@subscribed]),
        events(
          v10(),
          [put_in(@published, ["fields", Access.at(1), "type"], "string")],
          [@subscribed]
        ),
        events(v10(), [Map.delete(@published, "idempotent_on")], [@subscribed]),
        events(v10(), [@published], [@subscribed, %{@subscribed | "name" => "billing.paid.v1"}])
      ]

      digests = Enum.map(changes, &parsed(&1).authority_digest)

      assert Enum.uniq([base.authority_digest | digests]) == [base.authority_digest | digests]
    end

    test "stays when only the consumers of a subscription change" do
      more = %{
        @subscribed
        | "consumers" => ["ledger.audit:inbox:invoice_issued" | @subscribed["consumers"]]
      }

      base = parsed(events(v10(), [@published], [@subscribed]))
      consumers = parsed(events(v10(), [@published], [more]))

      refute consumers.digest == base.digest
      assert consumers.authority_digest == base.authority_digest
    end

    test "of a v10 that names no event is the v9's, and empty lists are lists left out" do
      v9 = parsed(Map.put(fixture(), "schema", "ehos.manifest/v9"))
      none = parsed(v10())
      empty = parsed(events(v10(), [], []))

      assert none.authority_digest == v9.authority_digest
      assert none.authority_digest == parsed(fixture()).authority_digest
      assert empty.digest == none.digest
      refute Map.has_key?(none.authority, "publishes")
      refute Map.has_key?(none.authority, "needs")
    end
  end

  describe "the review" do
    test "names each publication and subscription added, removed or changed" do
      from = parsed(events(v10(), [@published], [@subscribed])).authority

      changed = %{
        @published
        | "fields" => [
            %{"name" => "entry_id", "type" => "string"},
            %{"name" => "amount", "type" => "decimal"}
          ],
          "idempotent_on" => ["amount"]
      }

      added = %{"name" => "ledger.month_closed.v1", "fields" => []}
      paid = %{@subscribed | "name" => "billing.paid.v1"}
      to = parsed(events(v10(), [changed, added], [paid])).authority

      diff = Applications.diff(from, to)

      assert Map.take(diff, [
               :publications_added,
               :publications_removed,
               :publications_changed,
               :subscriptions_added,
               :subscriptions_removed
             ]) == %{
               publications_added: ["ledger.month_closed.v1"],
               publications_removed: [],
               publications_changed: [
                 %{
                   name: "ledger.entry_recorded.v1",
                   fields_added: ["amount: decimal", "entry_id: string"],
                   fields_removed: ["entry_id: id", "recorded_at: timestamp"],
                   idempotent_on: %{from: ["entry_id"], to: ["amount"]}
                 }
               ],
               subscriptions_added: ["billing.paid.v1"],
               subscriptions_removed: ["billing.invoice_issued.v1"]
             }

      assert Applications.diff(to, from).publications_removed == ["ledger.month_closed.v1"]
    end

    test "names nothing of events between two versions that name none" do
      diff = Applications.diff(parsed(fixture()).authority, parsed(v10()).authority)

      assert {diff.publications_added, diff.publications_removed, diff.publications_changed,
              diff.subscriptions_added, diff.subscriptions_removed} == {[], [], [], [], []}
    end
  end

  describe "refusals" do
    test "a published name under another application's, or not versioned, is refused" do
      document = %{v10() | "application" => "my"}

      document =
        put_in(document, ["offers"], %{
          "capabilities" => [
            %{
              "name" => "my.record",
              "command" => "record",
              "label" => "Record",
              "principals" => ["human"]
            }
          ],
          "roles" => [
            %{"name" => "my.clerk", "label" => "Clerk", "capabilities" => ["my.record"]}
          ]
        })

      for {name, reason} <- [
            {"my-shop.order_placed.v1",
             "must begin with my.: an application publishes under its own name"},
            {"my.order_placed",
             "must be <application>.<name>.v<n>: lowercase segments, the " <>
               "last a version"},
            {"my.Order.v1",
             "must be <application>.<name>.v<n>: lowercase segments, the " <>
               "last a version"},
            {"my.order.v0",
             "must be <application>.<name>.v<n>: lowercase segments, the " <>
               "last a version"}
          ] do
        publication = %{"name" => name, "fields" => []}

        assert refused(put_in(document, ["offers", "publishes"], [publication])) ==
                 ["offers.publishes[0].name: #{reason}"],
               name
      end
    end

    test "a field or a publication twice, or idempotent_on a field not carried, is refused" do
      twice = %{@published | "fields" => [hd(@published["fields"]) | @published["fields"]]}
      not_carried = %{@published | "idempotent_on" => ["visit_id"]}
      bad_field = %{@published | "fields" => [%{"name" => "Entry", "type" => "id\n"}]}
      unknown = Map.put(@published, "label", "Entry recorded")

      assert refused(
               events(
                 v10(),
                 [Map.delete(@published, "fields") |> Map.delete("idempotent_on")],
                 []
               )
             ) ==
               [
                 "offers.publishes[0].fields: is required: the fields the event carries, which may be none"
               ]

      assert refused(events(v10(), [twice], [])) ==
               ["offers.publishes[0].fields: lists recorded_at twice"]

      assert refused(events(v10(), [@published, @published], [])) ==
               ["offers.publishes: lists ledger.entry_recorded.v1 twice"]

      assert refused(events(v10(), [not_carried], [])) == [
               "offers.publishes[0].idempotent_on: names visit_id, which the publication " <>
                 "does not carry"
             ]

      assert refused(events(v10(), [%{bad_field | "idempotent_on" => []}], [])) == [
               "offers.publishes[0].fields[0].name: must be lowercase letters, digits and " <>
                 "underscores, starting with a letter",
               "offers.publishes[0].fields[0].type: must be printable ASCII characters, with no " <>
                 "space at either end"
             ]

      assert refused(events(v10(), [unknown], [])) ==
               [~s(offers.publishes[0]: "label" is not a field of ehos.manifest/v10)]
    end

    test "a subscription to the application's own name, or with a consumer not its own, is refused" do
      own = %{@subscribed | "name" => "ledger.entry_recorded.v1"}
      foreign = %{@subscribed | "consumers" => ["billing.invoices:inbox:invoice_issued"]}
      none = %{@subscribed | "consumers" => []}
      twice = %{@subscribed | "consumers" => @subscribed["consumers"] ++ @subscribed["consumers"]}

      assert refused(events(v10(), [], [own])) == [
               "needs.subscribes[0].name: is the application's own: an application does not " <>
                 "subscribe to itself"
             ]

      assert refused(events(v10(), [], [foreign])) == [
               "needs.subscribes[0].consumers: billing.invoices:inbox:invoice_issued is not " <>
                 "<contract id>:inbox:<name>, with a contract id under ledger"
             ]

      assert refused(events(v10(), [], [none])) ==
               ["needs.subscribes[0].consumers: should have at least 1 item(s)"]

      assert refused(events(v10(), [], [%{@subscribed | "consumers" => [nil]}])) ==
               ["needs.subscribes[0].consumers: must not contain null"]

      assert refused(events(v10(), [], [%{@subscribed | "name" => "ehos.person_invited.v1"}])) ==
               [
                 "needs.subscribes[0].name: is under ehos, the platform's own namespace, which " <>
                   "publishes no event"
               ]

      assert refused(events(v10(), [], [twice])) == [
               "needs.subscribes[0].consumers: lists ledger.entries:inbox:invoice_issued twice"
             ]

      assert refused(events(v10(), [], [@subscribed, @subscribed])) ==
               ["needs.subscribes: lists billing.invoice_issued.v1 twice"]
    end

    test "more events, fields or consumers than the bounds is refused" do
      publications =
        for n <- 1..(Offers.max_publications() + 1),
            do: %{"name" => "ledger.event_#{n}.v1", "fields" => []}

      fields =
        for n <- 1..(Publication.max_fields() + 1),
            do: %{"name" => "field_#{n}", "type" => "id"}

      subscriptions =
        for n <- 1..(Subscriptions.max_subscriptions() + 1),
            do: %{@subscribed | "name" => "billing.event_#{n}.v1"}

      consumers =
        for n <- 1..(Subscription.max_consumers() + 1), do: "ledger.entries:inbox:c#{n}"

      # Past the bound no entry is read, so a refused entry among them gives no reason of its own.
      assert refused(events(v10(), [%{"name" => "Bad"} | tl(publications)], [])) ==
               ["offers.publishes: lists 101 publications; at most 100 are accepted"]

      many = for n <- 1..(Publication.max_fields() + 1), do: "not_carried_#{n}"

      assert refused(events(v10(), [%{@published | "idempotent_on" => many}], [])) ==
               ["offers.publishes[0].idempotent_on: should have at most 100 item(s)"]

      assert refused(events(v10(), [%{"name" => "ledger.big.v1", "fields" => fields}], [])) ==
               ["offers.publishes[0].fields: lists 101 fields; at most 100 are accepted"]

      assert refused(events(v10(), [], subscriptions)) ==
               ["needs.subscribes: lists 101 subscriptions; at most 100 are accepted"]

      assert refused(events(v10(), [], [%{@subscribed | "consumers" => consumers}])) ==
               ["needs.subscribes[0].consumers: should have at most 20 item(s)"]

      repeated = List.duplicate("ledger.entries:inbox:c", Subscription.max_consumers() + 1)

      assert refused(events(v10(), [], [%{@subscribed | "consumers" => repeated}])) ==
               ["needs.subscribes[0].consumers: should have at most 20 item(s)"]
    end

    test "neither key is a field of v9 or earlier" do
      v9 = Map.put(fixture(), "schema", "ehos.manifest/v9")

      assert refused(put_in(v9, ["offers", "publishes"], [@published])) ==
               [~s(offers: "publishes" is not a field of ehos.manifest/v9)]

      assert refused(put_in(v9, ["needs", "subscribes"], [@subscribed])) ==
               ["needs.subscribes: is not a field of ehos.yaml/v1"]
    end

    test "a utility service publishes and subscribes to nothing" do
      service = %{
        "schema" => "ehos.manifest/v10",
        "ehos_yaml" => "ehos.yaml/v8",
        "kind" => "service",
        "application" => "invoice-pdf",
        "serves" => [%{"name" => "http", "port" => 8080}],
        "health" => %{"port" => 8081, "ready" => "/ready", "live" => "/live"}
      }

      assert refused(Map.put(service, "offers", %{"publishes" => [@published]})) == [
               "offers.publishes: is not for a utility service, which publishes no event: " <>
                 "remove it"
             ]

      assert refused(Map.put(service, "needs", %{"subscribes" => [@subscribed]})) == [
               "needs.subscribes: is not for a utility service, which subscribes to no event: " <>
                 "remove it"
             ]

      assert parsed(Map.merge(service, %{"offers" => %{"publishes" => []}})).digest ==
               parsed(Map.merge(service, %{"needs" => %{"subscribes" => []}})).digest
    end
  end
end
