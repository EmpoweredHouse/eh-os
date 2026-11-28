defmodule Ehos.PromotionsReadersTest do
  # D-132, FM-27: two applications in one production environment, one subscribing to a name the
  # other publishes. A promotion of the publisher that stops publishing it is refused at the
  # request and at the approval, unless it breaks its reader on purpose and someone who may approve
  # both sides approves it; what EHOS cannot tell is said, not refused.
  use Ehos.DataCase, async: true

  import Ehos.GraphDocumentFixtures
  import Ehos.PromotionReadersFixtures
  import Hammox

  alias Ehos.Audit.Event
  alias Ehos.Deployments.Deployment
  alias Ehos.Deployments.Promotion
  alias Ehos.Landscape
  alias Ehos.Landscape.{GraphDocument, Names}
  alias Ehos.Principals
  alias Ehos.Promotions
  alias Ehos.Promotions.Readers

  @moduletag evidence: "FM-27"

  @hidden "an application you may not open"

  setup :verify_on_exit!

  setup do
    two_applications()
  end

  defp request(c, scope, candidate, opts \\ []),
    do: Promotions.request(scope, c.sales.name, candidate.id, c.production.name, opts)

  defp refused(action),
    do: Repo.all(from e in Event, where: e.action == ^action and e.outcome == :refused)

  # sales publishes placed.v1 in production, and office there subscribes to it.
  defp office_reads_placed_v1(c) do
    in_production(c, c.sales, graph(c.sales, [v(c.sales, "placed.v1")]))
    in_production(c, c.office, graph(c.office, [], [v(c.sales, "placed.v1")]))
  end

  describe "a promotion that stops publishing a name a reader subscribes to" do
    setup c do
      office_reads_placed_v1(c)
      %{v2: candidate(c, c.sales, graph(c.sales, [v(c.sales, "placed.v2")]))}
    end

    test "is refused at the request, naming the name and the reader", c do
      assert {:error, {:would_be_refused, [reason]}} = request(c, c.developer, c.v2)
      assert reason =~ v(c.sales, "placed.v1")
      assert reason =~ c.office.name

      assert [%Event{reason: "would_be_refused", details: %{"readers" => readers}}] =
               refused("promotion.request")

      assert readers["broken"] == %{
               v(c.sales, "placed.v1") => %{"applications" => [c.office.id], "hidden" => false}
             }
    end

    test "names a reader the requester may not open nowhere, nor counts it", c do
      assert {:error, {:would_be_refused, [reason]}} = request(c, c.stranger, c.v2)
      assert reason =~ v(c.sales, "placed.v1")
      assert reason =~ @hidden
      refute reason =~ c.office.name

      [own] = Principals.list_own_events(c.stranger)
      text = inspect(own)
      refute text =~ c.office.name
      refute text =~ c.office.id

      assert own.event.details["readers"]["broken"] == %{
               v(c.sales, "placed.v1") => %{"applications" => [], "hidden" => true}
             }
    end

    test "made as a break on purpose waits only for someone who may approve both sides", c do
      assert {:ok, promotion} =
               request(c, c.developer, c.v2, break: "office moves to v2 next week")

      assert promotion.break_reason == "office moves to v2 next week"
      assert promotion.breaks_readers == [c.office.id]

      refute Enum.any?(Promotions.waiting(c.owner), &(&1.id == promotion.id))
      assert Enum.any?(Promotions.waiting(c.both), &(&1.id == promotion.id))

      assert {:ok, review} = Promotions.review(c.owner, promotion.id)
      assert [reason] = review.breaks
      assert reason =~ @hidden
      refute review.breaks_held
      refute review.approvable?

      assert {:ok, review} = Promotions.review(c.both, promotion.id)
      assert [reason] = review.breaks
      assert reason =~ c.office.name
      assert review.breaks_held
      assert review.approvable?

      assert Promotions.approve(c.owner, promotion.id) == {:error, :readers_not_held}
      assert Repo.reload!(promotion).state == :requested

      assert {:ok, %Promotion{state: :approved}} = Promotions.approve(c.both, promotion.id)

      assert [%Event{details: details}] =
               Repo.all(
                 from e in Event,
                   where:
                     e.action == "promotion.approve" and e.outcome == :allowed and
                       fragment("?->>'promotion_id' = ?", e.details, ^promotion.id)
               )

      assert details["break_reason"] == "office moves to v2 next week"

      assert details["readers"]["broken"][v(c.sales, "placed.v1")]["applications"] == [
               c.office.id
             ]
    end

    test "keeps no reason in the record's refusals naming a reader", c do
      assert {:error, {:would_be_refused, [_named]}} = request(c, c.developer, c.v2)
      assert [%Event{details: %{"refusals" => [recorded]}}] = refused("promotion.request")
      assert recorded =~ @hidden
      refute recorded =~ c.office.name
    end

    test "made with a reason that is not one is refused", c do
      # 600 letters with a combining accent: 600 graphemes, 1200 code points, as the database counts.
      accented = String.duplicate("e\u0301", 600)

      for reason <- ["", " ", String.duplicate("a", 1025), "a\u0000b", 3, accented] do
        assert request(c, c.developer, c.v2, break: reason) == {:error, :invalid_break_reason}
      end
    end
  end

  # D-41 amends D-132: office's version in force subscribes to placed.v1, and its deployment
  # carried no document that says so.
  describe "a promotion that stops publishing a name a reader with no documents is granted" do
    @describetag evidence: "D-41"

    setup c do
      in_production(c, c.sales, graph(c.sales, [v(c.sales, "placed.v1")]))
      in_production(c, c.office, [], subscribes: [v(c.sales, "placed.v1")])
      %{v2: candidate(c, c.sales, graph(c.sales, [v(c.sales, "placed.v2")]))}
    end

    test "is refused at the request, naming the name and the reader", c do
      assert request(c, c.developer, c.v2) ==
               {:error,
                {:would_be_refused,
                 [
                   "publishes: #{v(c.sales, "placed.v1")} is read by #{c.office.name} there, " <>
                     "and the candidate does not publish it"
                 ]}}

      assert [%Event{details: %{"readers" => readers}}] = refused("promotion.request")

      assert readers["broken"] == %{
               v(c.sales, "placed.v1") => %{"applications" => [c.office.id], "hidden" => false}
             }
    end

    test "goes through once the reader's version in force no longer subscribes to it", c do
      in_production(c, c.office, [])

      assert {:ok, %Promotion{state: :requested}} = request(c, c.developer, c.v2)
      assert refused("promotion.request") == []
    end
  end

  test "is refused at the approval when a reader subscribed after it was requested", c do
    in_production(c, c.sales, graph(c.sales, [v(c.sales, "placed.v1")]))
    v2 = candidate(c, c.sales, graph(c.sales, [v(c.sales, "placed.v2")]))
    {:ok, promotion} = request(c, c.developer, v2)

    in_production(c, c.office, graph(c.office, [], [v(c.sales, "placed.v1")]))

    assert {:error, {:would_be_refused, [reason]}} = Promotions.approve(c.both, promotion.id)
    assert reason =~ c.office.name
    assert Repo.reload!(promotion).state == :requested
  end

  test "a candidate publishing both versions is promoted, and then one publishing only v2", c do
    office_reads_placed_v1(c)

    both =
      candidate(c, c.sales, graph(c.sales, [v(c.sales, "placed.v1"), v(c.sales, "placed.v2")]))

    assert {:ok, promotion} = request(c, c.developer, both)
    assert {:ok, %Promotion{deployment: deployment}} = Promotions.approve(c.owner, promotion.id)
    assert_receive {:written, _}
    activated(Repo.reload!(deployment))

    # office moves to v2; sales may stop v1.
    in_production(c, c.office, graph(c.office, [], [v(c.sales, "placed.v2")]))
    v2 = candidate(c, c.sales, graph(c.sales, [v(c.sales, "placed.v2")]))
    assert {:ok, _promotion} = request(c, c.developer, v2)
  end

  test "a candidate with no documents is refused while a reader depends on what sales publishes",
       c do
    office_reads_placed_v1(c)
    bare = candidate(c, c.sales, [])
    assert {:error, {:would_be_refused, [_reason]}} = request(c, c.developer, bare)
  end

  test "when sales in production declares nothing EHOS read, the promotion says it cannot tell",
       c do
    in_production(c, c.sales, [ledger_graph_of_version(2)])
    in_production(c, c.office, graph(c.office, [], [v(c.sales, "placed.v1")]))
    v2 = candidate(c, c.sales, graph(c.sales, [v(c.sales, "placed.v2")]))

    assert {:ok, promotion} = request(c, c.developer, v2)
    assert {:ok, review} = Promotions.review(c.developer, promotion.id)
    assert review.refusals == []
    assert [said] = review.readers_said
    assert said =~ "cannot be told"
  end

  test "a reader that went first refuses nothing, and is said", c do
    in_production(c, c.sales, graph(c.sales, [v(c.sales, "placed.v1")]))
    in_production(c, c.office, graph(c.office, [], [v(c.sales, "invoiced.v1")]))
    next = candidate(c, c.sales, graph(c.sales, [v(c.sales, "placed.v1")]))

    assert {:ok, promotion} = request(c, c.developer, next)
    assert {:ok, review} = Promotions.review(c.developer, promotion.id)
    assert [said] = review.readers_said
    assert said =~ v(c.sales, "invoiced.v1")
    assert said =~ "changes nothing"
  end

  test "a reader's pending deployment counts as an active one; a failed one does not", c do
    in_production(c, c.sales, graph(c.sales, [v(c.sales, "placed.v1")]))

    pending =
      in_production(c, c.office, graph(c.office, [], [v(c.sales, "placed.v1")]), active: false)

    assert pending.state in [:pending, :activating]

    v2 = candidate(c, c.sales, graph(c.sales, [v(c.sales, "placed.v2")]))
    assert {:error, {:would_be_refused, _}} = request(c, c.developer, v2)

    Repo.update_all(from(d in Deployment, where: d.id == ^pending.id), set: [state: :failed])
    assert {:ok, _promotion} = request(c, c.developer, v2)
  end

  test "the candidate's subscription is said only of a publisher the person may open", c do
    in_production(c, c.office, graph(c.office, [v(c.office, "visit.v1")]))
    next = candidate(c, c.sales, graph(c.sales, [], [v(c.office, "visit.v2")]))
    {:ok, promotion} = request(c, c.developer, next)

    assert {:ok, review} = Promotions.review(c.developer, promotion.id)
    assert [said] = review.readers_said
    assert said =~ v(c.office, "visit.v2")

    assert {:ok, review} = Promotions.review(c.stranger, promotion.id)
    assert review.readers_said == []
  end

  test "an application not checked is named to whom may open it, and said once to others", c do
    in_production(c, c.office, [])
    next = candidate(c, c.sales, graph(c.sales, [v(c.sales, "placed.v1")]))
    {:ok, promotion} = request(c, c.developer, next)

    assert {:ok, %{readers_said: [said]}} = Promotions.review(c.developer, promotion.id)
    assert said =~ c.office.name

    assert {:ok, %{readers_said: [said]}} = Promotions.review(c.stranger, promotion.id)
    assert said == "not checked: " <> @hidden <> " there"
  end

  test "more reasons than it says are cut, the last saying there are more", c do
    names = for i <- 1..(Readers.max_said() + 5), do: v(c.sales, "fact#{i}.v1")
    in_production(c, c.sales, graph(c.sales, names))
    in_production(c, c.office, graph(c.office, [], names))
    none = candidate(c, c.sales, graph(c.sales, []))

    assert {:error, {:would_be_refused, reasons}} = request(c, c.developer, none)
    assert length(reasons) == Readers.max_said()
    assert List.last(reasons) == "publishes: and more, not listed"
  end

  test "the names a document publishes and subscribes to are kept beside it", c do
    deployment =
      candidate(c, c.sales, graph(c.sales, [v(c.sales, "placed.v1")], [v(c.office, "visit.v1")]))

    [kept] = Landscape.documents(deployment)

    rows =
      Repo.all(
        from n in "graph_document_names",
          where: n.graph_document_id == type(^kept.id, :binary_id),
          select: {n.publishes, n.name}
      )

    assert Enum.sort(rows) ==
             Enum.sort(
               for(n <- Names.published(kept.document), do: {true, n}) ++
                 for(n <- Names.subscribed(kept.document), do: {false, n})
             )

    assert {true, v(c.sales, "placed.v1")} in rows
    assert {false, v(c.office, "visit.v1")} in rows
  end

  test "a break on purpose of nothing is an ordinary request", c do
    in_production(c, c.sales, graph(c.sales, [v(c.sales, "placed.v1")]))
    next = candidate(c, c.sales, graph(c.sales, [v(c.sales, "placed.v1")]))

    assert {:ok, %Promotion{break_reason: nil, breaks_readers: []}} =
             request(c, c.developer, next, break: "just in case")
  end

  test "a break on purpose is refused for a reader it did not break when asked for", c do
    office_reads_placed_v1(c)
    v2 = candidate(c, c.sales, graph(c.sales, [v(c.sales, "placed.v2")]))
    {:ok, promotion} = request(c, c.developer, v2, break: "office follows")

    # Another application starts reading placed.v1 after the request.
    audit =
      Ehos.PromotionReadersFixtures.application(
        c.admin,
        "audit-#{System.unique_integer([:positive])}"
      )

    Ehos.AuthorityFixtures.bind_role(
      c.developer.person,
      "ehos.application_administrator",
      {:application, audit.id}
    )

    in_production(c, audit, graph(audit, [], [v(c.sales, "placed.v1")]))

    assert {:error, {:would_be_refused, [reason]}} = Promotions.approve(c.admin, promotion.id)
    assert reason =~ audit.name
    refute reason =~ c.office.name

    # Its review offers no approval the approval would refuse.
    assert {:ok, review} = Promotions.review(c.admin, promotion.id)
    assert [refused] = review.refusals
    assert refused =~ audit.name
    assert [broken] = review.breaks
    assert broken =~ c.office.name
    refute review.approvable?

    # Asked again for the same reason, it is a request of its own, breaking both.
    assert {:ok, again} = request(c, c.developer, v2, break: "office follows")
    assert again.id != promotion.id
    assert Enum.sort(again.breaks_readers) == Enum.sort([c.office.id, audit.id])
  end

  test "a reader that also skipped another version is checked by what it read", c do
    in_production(c, c.sales, graph(c.sales, [v(c.sales, "placed.v1")]))

    in_production(
      c,
      c.office,
      graph(c.office, [], [v(c.sales, "placed.v1")]) ++ [ledger_graph_of_version(2)]
    )

    v2 = candidate(c, c.sales, graph(c.sales, [v(c.sales, "placed.v2")]))
    assert {:error, {:would_be_refused, [_reason]}} = request(c, c.developer, v2)

    both =
      candidate(c, c.sales, graph(c.sales, [v(c.sales, "placed.v1"), v(c.sales, "placed.v2")]))

    {:ok, promotion} = request(c, c.developer, both)
    assert {:ok, %{readers_said: []}} = Promotions.review(c.developer, promotion.id)
  end

  test "asked for again as a break, after a plain request waits, is a request of its own", c do
    in_production(c, c.sales, graph(c.sales, [v(c.sales, "placed.v1")]))
    v2 = candidate(c, c.sales, graph(c.sales, [v(c.sales, "placed.v2")]))
    {:ok, plain} = request(c, c.developer, v2)

    in_production(c, c.office, graph(c.office, [], [v(c.sales, "placed.v1")]))

    assert {:ok, %Promotion{break_reason: "office follows"} = broken} =
             request(c, c.developer, v2, break: "office follows")

    assert broken.id != plain.id
    assert broken.breaks_readers == [c.office.id]
    assert {:ok, again} = request(c, c.developer, v2, break: "office follows")
    assert again.id == broken.id
  end

  test "a document an older EHOS kept without its names is read for them", c do
    in_production(c, c.sales, graph(c.sales, [v(c.sales, "placed.v1")]))
    office = in_production(c, c.office, graph(c.office, [], [v(c.sales, "placed.v1")]))
    [kept] = Landscape.documents(office)

    # As an instance from before D-132 keeps one while an upgrade rolls: no names beside it.
    Repo.delete_all(
      from n in "graph_document_names", where: n.graph_document_id == type(^kept.id, :binary_id)
    )

    Repo.update_all(from(g in GraphDocument, where: g.id == ^kept.id), set: [names_kept: false])

    v2 = candidate(c, c.sales, graph(c.sales, [v(c.sales, "placed.v2")]))
    assert {:error, {:would_be_refused, [reason]}} = request(c, c.developer, v2)
    assert reason =~ c.office.name
  end
end
