defmodule Ehos.DomainFeedTest do
  # The domain feed (D-EI): what the renderer makes of each activation in a production
  # environment, and what a recipient of the `ei` role reads of it. A renderer process and the
  # renders' tasks call the mocked renderer, so the mocks are global.
  use Ehos.DataCase, async: false
  use ExUnitProperties

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.DomainFeedFixtures
  import Ehos.GraphDocumentFixtures, only: [ledger_contract_graph: 2]
  import ExUnit.CaptureLog
  import Hammox

  alias Ehos.DomainFeed
  alias Ehos.DomainFeed.{Activation, Part, Renderer, RenderImpl, RenderMock}
  alias Ehos.Landscape.GraphDocument
  alias EhosContract.GraphRenderer.Business

  @moduletag evidence: "D-EI"

  setup :set_mox_global
  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    %{feed: feed(administrator)}
  end

  describe "rendering" do
    test "the first activation is a full item, and the next the change from it", %{feed: feed} do
      first = activated(feed, [graph(feed, "Bookkeeping")])
      assert DomainFeed.render_next() == {:rendered, :item}
      second = activated(feed, [graph(feed, "Accounts")])
      assert DomainFeed.render_next() == {:rendered, :item}
      assert DomainFeed.render_next() == :none

      assert {:ok, page} = DomainFeed.page(feed, nil, 10)
      assert_described(page, "FeedPage")

      assert summary(page) == [
               {item(feed, first), "full", nil, version(first), nil},
               {item(feed, second), "change", version(first), version(second), nil}
             ]

      assert page.next == item(feed, second)
      assert [%{scope: "domain", heading: "Overview"} | _parts] = hd(page.items).parts
    end

    test "a change is counted from the last activation the feed described, since it", %{
      feed: feed
    } do
      first = activated(feed, [graph(feed, "Bookkeeping")])
      _none = activated(feed, [])
      third = activated(feed, [graph(feed, "Accounts")])

      assert rendered_all() == [:item, :no_documents, :item]

      assert {:ok, page} = DomainFeed.page(feed, nil, 10)

      assert summary(page) == [
               {item(feed, first), "full", nil, version(first), nil},
               {item(feed, third), "change", version(first), version(third), version(first)}
             ]
    end

    test "a change that is none for the business makes no item", %{feed: feed} do
      _first = activated(feed, [graph(feed, "Bookkeeping")])
      _same = activated(feed, [graph(feed, "Bookkeeping", &Map.put(&1, "version", "9.9.9"))])

      assert rendered_all() == [:item, :no_change]
      assert {:ok, %{items: [%{kind: "full"}]}} = DomainFeed.page(feed, nil, 10)
    end

    test "an activation carrying the same documents as the last is not read", %{feed: feed} do
      documents = [graph(feed, "Bookkeeping")]
      _first = activated(feed, documents)
      _again = activated(feed, documents)
      stub(RenderMock, :digest, &RenderImpl.digest/0)
      expect(RenderMock, :document, 1, &RenderImpl.document/2)

      assert DomainFeed.render_next(render: RenderMock) == {:rendered, :item}
      assert DomainFeed.render_next(render: RenderMock) == {:rendered, :no_change}
    end

    test "A, B, A and B again give an item for each B", %{feed: feed} do
      a = graph(feed, "Bookkeeping")
      b = graph(feed, "Accounts")
      activations = for documents <- [a, b, a, b], do: activated(feed, [documents])

      assert rendered_all() == [:item, :item, :item, :item]
      assert {:ok, page} = DomainFeed.page(feed, nil, 10)
      assert Enum.map(page.items, & &1.item) == Enum.map(activations, &item(feed, &1))
      assert Enum.map(page.items, & &1.kind) == ["full", "change", "change", "change"]
    end

    test "two renderers of one activation write one item", %{feed: feed} do
      first = activated(feed, [graph(feed, "Bookkeeping")])
      test = self()
      stub(RenderMock, :digest, &RenderImpl.digest/0)

      stub(RenderMock, :document, fn documents, budget ->
        send(test, {:rendering, self()})
        assert_receive :go, 5_000
        RenderImpl.document(documents, budget)
      end)

      renders =
        for _node <- 1..2, do: Task.async(fn -> DomainFeed.render_next(render: RenderMock) end)

      assert_receive {:rendering, one}, 5_000
      assert_receive {:rendering, other}, 5_000
      for render <- [one, other], do: send(render, :go)

      assert Enum.sort(Task.await_many(renders)) == [{:rendered, :already}, {:rendered, :item}]
      assert {:ok, %{items: [%{item: item}]}} = DomainFeed.page(feed, nil, 10)
      assert item == item(feed, first)
    end

    test "an activation not described yet holds back the items after it", %{feed: feed} do
      first = activated(feed, [graph(feed, "Bookkeeping")])
      assert DomainFeed.render_next() == {:rendered, :item}
      last = activated(feed, [graph(feed, "Ledger")])
      later = activated_as(feed, [graph(feed, "Accounts")], last.id + 1_000)
      assert DomainFeed.render_next() == {:rendered, :item}
      assert DomainFeed.render_next() == {:rendered, :item}
      # One that committed after the later one was rendered, numbered before it.
      _late = activated_as(feed, [graph(feed, "Books")], last.id + 500)
      key = {feed.application_id, feed.environment_id}
      assert {:ok, %{item: current}} = DomainFeed.current(feed)
      assert current == item(feed, last)
      assert DomainFeed.current_items([key]) == %{key => last.deployment_id}

      assert {:ok, %{items: items}} = DomainFeed.page(feed, nil, 10)
      assert Enum.map(items, & &1.item) == [item(feed, first), item(feed, last)]

      assert DomainFeed.render_next() == {:rendered, :item}
      assert {:ok, %{items: items}} = DomainFeed.page(feed, nil, 10)
      assert length(items) == 4
      assert List.last(items).item == item(feed, later)
    end

    test "documents kept under another schema give a full item, since the last", %{feed: feed} do
      first = activated(feed, [graph(feed, "Bookkeeping")])
      assert DomainFeed.render_next() == {:rendered, :item}
      # Kept before EHOS recorded the schema each document was pruned with.
      {1, _} = Repo.update_all(GraphDocument, set: [schema_digest: nil])
      second = activated(feed, [graph(feed, "Accounts")])
      assert DomainFeed.render_next() == {:rendered, :item}

      assert {:ok, page} = DomainFeed.page(feed, nil, 10)

      assert summary(page) == [
               {item(feed, first), "full", nil, version(first), nil},
               {item(feed, second), "full", nil, version(second), version(first)}
             ]
    end

    test "a document that both deployments carry is no reason for a full item", %{feed: feed} do
      contract = ledger_contract_graph("ledger.bookkeeping", & &1)
      _first = activated(feed, [graph(feed, "Bookkeeping"), contract])
      assert DomainFeed.render_next() == {:rendered, :item}
      # The contract never changes, so its row never has the digest.
      {2, _} = Repo.update_all(GraphDocument, set: [schema_digest: nil])

      _changed = activated(feed, [graph(feed, "Accounts"), contract])
      _next = activated(feed, [graph(feed, "Ledger"), contract])
      assert rendered_all() == [:item, :item]

      assert {:ok, page} = DomainFeed.page(feed, nil, 10)
      # The first change of a document kept under another schema is whole, and it alone.
      assert Enum.map(page.items, & &1.kind) == ["full", "full", "change"]
    end
  end

  describe "a render that fails" do
    test "ends failed after three attempts on any node, and the next item is since it", %{
      feed: feed
    } do
      first = activated(feed, [graph(feed, "Bookkeeping")])
      assert DomainFeed.render_next() == {:rendered, :item}
      _failing = activated(feed, [graph(feed, "Accounts")])
      stub(RenderMock, :digest, &RenderImpl.digest/0)
      stub(RenderMock, :diff, fn _before, _after, _budget -> raise ArgumentError, "no" end)
      stub(RenderMock, :document, fn _documents, _budget -> raise ArgumentError, "no" end)

      capture_log(fn ->
        assert DomainFeed.render_next(render: RenderMock) == {:retry, "error"}
        other_node = Task.async(fn -> DomainFeed.render_next(render: RenderMock) end)
        assert Task.await(other_node) == {:retry, "error"}
        assert DomainFeed.render_next(render: RenderMock) == {:rendered, :failed}
      end)

      third = activated(feed, [graph(feed, "Ledger")])
      assert DomainFeed.render_next() == {:rendered, :item}

      assert {:ok, page} = DomainFeed.page(feed, nil, 10)

      assert summary(page) == [
               {item(feed, first), "full", nil, version(first), nil},
               {item(feed, third), "change", version(first), version(third), version(first)}
             ]
    end

    test "after an activation with no change and a failed one, the next item is since the unchanged",
         %{feed: feed} do
      documents = [graph(feed, "Bookkeeping")]
      first = activated(feed, documents)
      unchanged = activated(feed, documents)
      assert rendered_all() == [:item, :no_change]
      _failing = activated(feed, [graph(feed, "Accounts")])
      stub(RenderMock, :digest, &RenderImpl.digest/0)
      stub(RenderMock, :diff, fn _before, _after, _budget -> raise ArgumentError, "no" end)
      stub(RenderMock, :document, fn _documents, _budget -> raise ArgumentError, "no" end)

      capture_log(fn ->
        assert DomainFeed.render_next(render: RenderMock) == {:retry, "error"}
        assert DomainFeed.render_next(render: RenderMock) == {:retry, "error"}
        assert DomainFeed.render_next(render: RenderMock) == {:rendered, :failed}
      end)

      last = activated(feed, [graph(feed, "Ledger")])
      assert DomainFeed.render_next() == {:rendered, :item}

      assert {:ok, page} = DomainFeed.page(feed, nil, 10)

      assert summary(page) == [
               {item(feed, first), "full", nil, version(first), nil},
               {item(feed, last), "change", version(unchanged), version(last), version(unchanged)}
             ]
    end

    test "a change from documents the renderer refuses is a full item at the third attempt", %{
      feed: feed
    } do
      # An earlier renderer described the first activation's documents, which this one refuses.
      first = activated(feed, [graph(feed, "Bookkeeping", &twice/1)])
      stub(RenderMock, :digest, &RenderImpl.digest/0)

      expect(RenderMock, :document, fn _documents, budget ->
        RenderImpl.document([feed |> graph("Bookkeeping") |> Jason.decode!()], budget)
      end)

      assert DomainFeed.render_next(render: RenderMock) == {:rendered, :item}

      second = activated(feed, [graph(feed, "Accounts")])

      log =
        capture_log(fn ->
          assert DomainFeed.render_next() == {:retry, "error"}
          assert DomainFeed.render_next() == {:retry, "error"}
          assert DomainFeed.render_next() == {:rendered, :item}
        end)

      assert log =~ "partnership:twice"

      assert DomainFeed.states([second.deployment_id]) ==
               %{second.deployment_id => %{outcome: "item", reason: nil}}

      third = activated(feed, [graph(feed, "Ledger")])
      assert DomainFeed.render_next() == {:rendered, :item}

      assert {:ok, page} = DomainFeed.page(feed, nil, 10)
      assert_described(page, "FeedPage")

      assert summary(page) == [
               {item(feed, first), "full", nil, version(first), nil},
               {item(feed, second), "full", nil, version(second), version(first)},
               {item(feed, third), "change", version(second), version(third), nil}
             ]
    end

    test "a change two nodes fail at once is still tried as a full item before it is failed", %{
      feed: feed
    } do
      first = activated(feed, [graph(feed, "Bookkeeping")])
      assert DomainFeed.render_next() == {:rendered, :item}
      second = activated(feed, [graph(feed, "Accounts")])
      test = self()
      stub(RenderMock, :digest, &RenderImpl.digest/0)
      stub(RenderMock, :document, &RenderImpl.document/2)

      stub(RenderMock, :diff, fn _before, _after, _budget ->
        send(test, {:rendering, self()})
        assert_receive :go, 5_000
        raise ArgumentError, "no"
      end)

      capture_log(fn ->
        renders =
          for _node <- 1..3, do: Task.async(fn -> DomainFeed.render_next(render: RenderMock) end)

        rendering =
          for _node <- 1..3 do
            assert_receive {:rendering, render}, 5_000
            render
          end

        for render <- rendering, do: send(render, :go)
        assert Task.await_many(renders) == List.duplicate({:retry, "error"}, 3)
      end)

      assert DomainFeed.render_next(render: RenderMock) == {:rendered, :item}

      assert {:ok, page} = DomainFeed.page(feed, item(feed, first), 10)
      assert summary(page) == [{item(feed, second), "full", nil, version(second), version(first)}]
    end

    test "an item of more parts than one statement can insert is written", %{feed: feed} do
      described = activated(feed, [graph(feed, "Bookkeeping")])
      stub(RenderMock, :digest, &RenderImpl.digest/0)

      # An insert takes 13 parameters for each part, and PostgreSQL at most 65,535 of them.
      stub(RenderMock, :document, fn documents, budget ->
        [part | _rest] = RenderImpl.document(documents, budget)
        List.duplicate(part, 5_100)
      end)

      assert DomainFeed.render_next(render: RenderMock) == {:rendered, :item}

      parts = from p in Part, where: p.activation_id == ^described.id
      assert Repo.aggregate(parts, :count) == 5_100
      assert Repo.aggregate(parts, :max, :position) == 5_100
    end

    test "an item the database refuses ends failed, and another application's is described", %{
      feed: feed
    } do
      refused = activated(feed, [graph(feed, "Bookkeeping")])
      other = feed(feed.administrator)
      described = activated(other, [graph(other, "Accounts")])
      stub(RenderMock, :digest, &RenderImpl.digest/0)
      stub(RenderMock, :document, &refused_by_the_database(RenderImpl.document(&1, &2)))

      log =
        capture_log(fn ->
          assert DomainFeed.render_next(render: RenderMock) == {:retry, "error"}
          assert DomainFeed.render_next(render: RenderMock) == {:retry, "error"}
          assert DomainFeed.render_next(render: RenderMock) == {:rendered, :failed}
        end)

      assert log =~ "activation #{refused.id}"
      assert DomainFeed.render_next() == {:rendered, :item}

      assert DomainFeed.states([refused.deployment_id, described.deployment_id]) == %{
               refused.deployment_id => %{outcome: "failed", reason: "error"},
               described.deployment_id => %{outcome: "item", reason: nil}
             }
    end

    test "a change the database refuses is a full item at the third attempt", %{feed: feed} do
      first = activated(feed, [graph(feed, "Bookkeeping")])
      assert DomainFeed.render_next() == {:rendered, :item}
      second = activated(feed, [graph(feed, "Accounts")])
      stub(RenderMock, :digest, &RenderImpl.digest/0)
      stub(RenderMock, :document, &RenderImpl.document/2)
      stub(RenderMock, :diff, &refused_by_the_database(RenderImpl.diff(&1, &2, &3)))

      capture_log(fn ->
        assert DomainFeed.render_next(render: RenderMock) == {:retry, "error"}
        assert DomainFeed.render_next(render: RenderMock) == {:retry, "error"}
        assert DomainFeed.render_next(render: RenderMock) == {:rendered, :item}
      end)

      assert {:ok, page} = DomainFeed.page(feed, item(feed, first), 10)
      assert summary(page) == [{item(feed, second), "full", nil, version(second), version(first)}]
    end

    # The column is renamed in the test's transaction, which ends with it.
    test "an activation whose documents cannot be read ends failed", %{feed: feed} do
      unread = activated(feed, [graph(feed, "Bookkeeping")])
      after_it = activated(feed(feed.administrator), [])
      Repo.query!("ALTER TABLE graph_documents RENAME COLUMN document TO renamed")

      capture_log(fn ->
        assert DomainFeed.render_next() == {:retry, "error"}
        assert DomainFeed.render_next() == {:retry, "error"}
        assert DomainFeed.render_next() == {:rendered, :failed}
      end)

      assert DomainFeed.render_next() == {:rendered, :no_documents}

      assert %{outcome: "failed"} =
               DomainFeed.states([unread.deployment_id])[unread.deployment_id]

      assert %{outcome: "no_documents"} =
               DomainFeed.states([after_it.deployment_id])[after_it.deployment_id]
    end

    test "a document with two relations of one id, which EHOS keeps, ends failed", %{feed: feed} do
      first = activated(feed, [graph(feed, "Bookkeeping")])
      assert DomainFeed.render_next() == {:rendered, :item}
      refused = activated(feed, [graph(feed, "Accounts", &twice/1)])

      log =
        capture_log(fn ->
          assert DomainFeed.render_next() == {:retry, "error"}
          assert DomainFeed.render_next() == {:retry, "error"}
          assert DomainFeed.render_next() == {:rendered, :failed}
        end)

      assert log =~ "partnership:twice"

      assert DomainFeed.states([refused.deployment_id]) ==
               %{refused.deployment_id => %{outcome: "failed", reason: "error"}}

      third = activated(feed, [graph(feed, "Ledger")])
      assert DomainFeed.render_next() == {:rendered, :item}

      assert {:ok, page} = DomainFeed.page(feed, nil, 10)

      assert summary(page) == [
               {item(feed, first), "full", nil, version(first), nil},
               {item(feed, third), "change", version(first), version(third), version(first)}
             ]
    end

    test "a render that raises or runs past its bound fails, and the renderer goes on", %{
      feed: feed
    } do
      raising = activated(feed, [graph(feed, "Bookkeeping")])
      stub(RenderMock, :digest, &RenderImpl.digest/0)

      stub(RenderMock, :document, fn _documents, _budget ->
        if :persistent_term.get({__MODULE__, :slow}, false), do: Process.sleep(1_000)
        raise ArgumentError, "the renderer failed"
      end)

      capture_log(fn ->
        renderer =
          start_supervised!(
            {Renderer, name: :renderer_under_test, interval: 20, render: RenderMock, timeout: 100}
          )

        failed = %{raising.deployment_id => %{outcome: "failed", reason: "error"}}

        assert eventually(fn -> DomainFeed.states([raising.deployment_id]) end, &(&1 == failed)) ==
                 failed

        :persistent_term.put({__MODULE__, :slow}, true)
        slow = activated(feed, [graph(feed, "Accounts")])
        :ok = DomainFeed.notify()

        timed_out = %{slow.deployment_id => %{outcome: "failed", reason: "timeout"}}

        assert eventually(fn -> DomainFeed.states([slow.deployment_id]) end, &(&1 == timed_out)) ==
                 timed_out

        assert Process.alive?(renderer)
        :persistent_term.erase({__MODULE__, :slow})
      end)
    end

    # The table is renamed in the test's transaction, so each query of the renderer fails.
    test "the renderer goes on after the database failed it", %{feed: feed} do
      described = activated(feed, [graph(feed, "Bookkeeping")])
      Repo.query!("ALTER TABLE domain_feed_outcomes RENAME TO renamed")
      started = self()

      log =
        capture_log(fn ->
          renderer =
            start_supervised!({Renderer, name: :renderer_under_test, interval: 60_000})

          # Answered once its first pass has ended.
          _state = :sys.get_state(renderer)
          send(started, {:renderer, renderer})
        end)

      assert log =~ "the domain feed could not render"
      assert_received {:renderer, renderer}

      Repo.query!("ALTER TABLE renamed RENAME TO domain_feed_outcomes")
      :ok = DomainFeed.notify()

      assert %{outcome: "item"} =
               eventually(
                 fn -> DomainFeed.states([described.deployment_id])[described.deployment_id] end,
                 &(&1.outcome == "item")
               )

      assert Process.whereis(:renderer_under_test) == renderer
    end

    test "the renderer runs its backfill at the start, and with each sweep until it succeeds" do
      test = self()

      attempts = :counters.new(1, [])

      backfill = fn ->
        send(test, :backfill)
        :ok = :counters.add(attempts, 1, 1)
        if :counters.get(attempts, 1) < 3, do: raise("the database did not answer")
        send(test, :backfilled)
      end

      log =
        capture_log(fn ->
          start_supervised!(
            {Renderer, name: :renderer_under_test, interval: 20, backfill: backfill}
          )

          assert_receive :backfilled, 5_000
        end)

      assert log =~ "could not record the deployments active before it"
      for _attempt <- 1..3, do: assert_received(:backfill)
      # Five sweeps more, and none runs it again.
      refute_receive :backfill, 100
    end

    test "a render that builds large binaries on a small heap ends failed for its memory", %{
      feed: feed
    } do
      large = activated(feed, [graph(feed, "Bookkeeping")])
      stub(RenderMock, :digest, &RenderImpl.digest/0)

      # 128 binaries of 1 MiB, twice the bound, which the heap holds as 128 references.
      stub(RenderMock, :document, fn documents, budget ->
        built = for byte <- 1..128, do: :binary.copy(<<byte>>, 1_048_576)
        [part | _rest] = RenderImpl.document(documents, budget)
        [%{part | bytes: IO.iodata_length(built)}]
      end)

      assert DomainFeed.render_next(render: RenderMock) == {:retry, "memory"}
      assert DomainFeed.render_next(render: RenderMock) == {:retry, "memory"}
      assert DomainFeed.render_next(render: RenderMock) == {:rendered, :failed}

      assert DomainFeed.states([large.deployment_id]) ==
               %{large.deployment_id => %{outcome: "failed", reason: "memory"}}
    end

    test "a contract's document near the largest that EHOS takes is described, and a change of it",
         %{feed: feed} do
      documents = fn rule -> [graph(feed, "Bookkeeping"), largest_contract(rule)] end
      assert byte_size(largest_contract("A booking")) in 950_000..1_048_576
      first = activated(feed, documents.("A booking"))
      second = activated(feed, documents.("An entry"))

      assert rendered_all() == [:item, :item]
      assert {:ok, page} = DomainFeed.page(feed, nil, 10)

      assert summary(page) == [
               {item(feed, first), "full", nil, version(first), nil},
               {item(feed, second), "change", version(first), version(second), nil}
             ]

      assert {:ok, %{item: current}} = DomainFeed.current(feed)
      assert current == item(feed, second)
    end

    test "a change larger than the role may answer is a full item at the third attempt", %{
      feed: feed
    } do
      first = activated(feed, [graph(feed, "Bookkeeping")])
      assert DomainFeed.render_next() == {:rendered, :item}
      second = activated(feed, [graph(feed, "Accounts")])
      stub(RenderMock, :digest, &RenderImpl.digest/0)
      stub(RenderMock, :document, &RenderImpl.document/2)

      stub(RenderMock, :diff, fn before, documents, budget ->
        [part | _rest] = RenderImpl.diff(before, documents, budget)
        [too_large(part)]
      end)

      assert DomainFeed.render_next(render: RenderMock) == {:retry, "too_large"}

      assert DomainFeed.states([second.deployment_id]) ==
               %{second.deployment_id => %{outcome: "pending", reason: "too_large"}}

      assert DomainFeed.render_next(render: RenderMock) == {:retry, "too_large"}
      assert DomainFeed.render_next(render: RenderMock) == {:rendered, :item}

      assert {:ok, page} = DomainFeed.page(feed, item(feed, first), 10)
      assert summary(page) == [{item(feed, second), "full", nil, version(second), version(first)}]
    end

    test "a whole description larger than the role may answer fails at once", %{feed: feed} do
      large = activated(feed, [graph(feed, "Bookkeeping")])
      stub(RenderMock, :digest, &RenderImpl.digest/0)

      stub(RenderMock, :document, fn documents, budget ->
        [part | _rest] = RenderImpl.document(documents, budget)
        [too_large(part)]
      end)

      assert DomainFeed.render_next(render: RenderMock) == {:rendered, :failed}

      assert DomainFeed.states([large.deployment_id]) ==
               %{large.deployment_id => %{outcome: "failed", reason: "too_large"}}
    end

    test "a whole description larger than the role may answer as JSON alone fails at once", %{
      feed: feed
    } do
      large = activated(feed, [graph(feed, "Bookkeeping")])
      stub(RenderMock, :digest, &RenderImpl.digest/0)

      # 3 MB of text, and 6 MB of JSON, which escapes each quotation mark.
      stub(RenderMock, :document, fn documents, budget ->
        [part | _rest] = RenderImpl.document(documents, budget)
        [%{part | markdown: String.duplicate("\"", 3_000_000), bytes: 3_000_000}]
      end)

      assert DomainFeed.render_next(render: RenderMock) == {:rendered, :failed}

      assert DomainFeed.states([large.deployment_id]) ==
               %{large.deployment_id => %{outcome: "failed", reason: "too_large"}}
    end
  end

  describe "parts" do
    test "the renderer is asked for parts of at most 30 rules and 12,000 bytes", %{feed: feed} do
      _first = activated(feed, [graph(feed, "Bookkeeping")])
      _second = activated(feed, [graph(feed, "Accounts")])
      test = self()
      stub(RenderMock, :digest, &RenderImpl.digest/0)

      stub(RenderMock, :document, fn documents, budget ->
        send(test, {:document, budget})
        RenderImpl.document(documents, budget)
      end)

      stub(RenderMock, :diff, fn before, after_documents, budget ->
        send(test, {:diff, budget})
        RenderImpl.diff(before, after_documents, budget)
      end)

      assert DomainFeed.render_next(render: RenderMock) == {:rendered, :item}
      assert DomainFeed.render_next(render: RenderMock) == {:rendered, :item}
      assert {:ok, _current} = DomainFeed.current(feed, render: RenderMock)

      budget = [rules: 30, bytes: 12_000]
      assert_received {:document, ^budget}
      assert_received {:diff, ^budget}
      assert_received {:document, ^budget}
    end

    test "a part says how many words it defines", %{feed: feed} do
      terms = [term("Ledger", "The book of accounts"), term("Entry", "One line of the ledger")]
      context = &put_in(&1, ["nodes", "context", Access.at(0), "terms"], terms)
      _first = activated(feed, [graph(feed, "Bookkeeping", context)])
      assert DomainFeed.render_next() == {:rendered, :item}

      assert {:ok, page} = DomainFeed.page(feed, nil, 10)
      assert_described(page, "FeedPage")
      parts = hd(page.items).parts
      assert [%{heading: "Bookkeeping", words: 2}] = Enum.filter(parts, &(&1.scope == "context"))
      assert Enum.all?(parts, &is_integer(&1.words))
    end

    test "a part kept before EHOS stored its words is served without them", %{feed: feed} do
      _first = activated(feed, [graph(feed, "Bookkeeping")])
      assert DomainFeed.render_next() == {:rendered, :item}
      assert {kept, nil} = Repo.update_all(Part, set: [words: nil])
      assert kept > 0

      assert {:ok, page} = DomainFeed.page(feed, nil, 10)
      assert_described(page, "FeedPage")
      refute Enum.any?(hd(page.items).parts, &Map.has_key?(&1, :words))
    end

    test "the renderer's digest covers each of its modules that writes the description" do
      digested = RenderImpl.modules()
      assert Enum.reject(reached(Business), &(&1 in digested)) == []
    end
  end

  describe "reading" do
    test "a page with no item names the item it was asked after as next", %{feed: feed} do
      assert DomainFeed.page(feed, nil, 10) == {:ok, %{items: [], next: nil}}
      first = activated(feed, [graph(feed, "Bookkeeping")])
      assert DomainFeed.render_next() == {:rendered, :item}

      assert {:ok, page} = DomainFeed.page(feed, item(feed, first), 10)
      assert page == %{items: [], next: item(feed, first)}
      assert_described(page, "FeedPage")
    end

    test "a page holds at most the items asked for", %{feed: feed} do
      activations = for label <- ~w(One Two Three), do: activated(feed, [graph(feed, label)])
      assert rendered_all() == [:item, :item, :item]

      assert {:ok, %{items: [_one, two], next: next}} = DomainFeed.page(feed, nil, 2)
      assert next == two.item
      assert {:ok, %{items: [three], next: last}} = DomainFeed.page(feed, next, 2)
      assert three.item == last
      assert last == item(feed, List.last(activations))
    end

    test "an item the feed does not hold is unknown, and current names the item to go on after",
         %{feed: feed} do
      _first = activated(feed, [graph(feed, "Bookkeeping")])
      second = activated(feed, [graph(feed, "Accounts")])
      assert rendered_all() == [:item, :item]
      restored = "#{feed.environment}/#{feed.application}/#{Ecto.UUID.generate()}"

      assert DomainFeed.page(feed, restored, 10) == {:error, :unknown_item}
      assert {:ok, current} = DomainFeed.current(feed)
      assert current.item == item(feed, second)
      assert DomainFeed.page(feed, current.item, 10) == {:ok, %{items: [], next: current.item}}
    end

    test "current names the newest item while a later activation is pending, and is kept", %{
      feed: feed
    } do
      assert DomainFeed.current(feed) == {:error, :no_document}
      first = activated(feed, [graph(feed, "Bookkeeping")])
      assert DomainFeed.render_next() == {:rendered, :item}
      _pending = activated(feed, [graph(feed, "Accounts")])
      digest = "sha256:" <> String.duplicate("c", 64)
      stub(RenderMock, :digest, fn -> digest end)
      expect(RenderMock, :document, 1, &RenderImpl.document/2)

      assert {:ok, current} = DomainFeed.current(feed, render: RenderMock)
      assert_described(current, "CurrentDocument")
      assert current.item == item(feed, first)
      assert current.version == version(first)
      assert current.renderer == digest
      assert DomainFeed.current(feed, render: RenderMock) == {:ok, current}
    end

    test "current answers rendering while its render runs past the wait", %{feed: feed} do
      _first = activated(feed, [graph(feed, "Bookkeeping")])
      assert DomainFeed.render_next() == {:rendered, :item}
      stub(RenderMock, :digest, fn -> "sha256:" <> String.duplicate("d", 64) end)

      stub(RenderMock, :document, fn documents, budget ->
        Process.sleep(300)
        RenderImpl.document(documents, budget)
      end)

      assert DomainFeed.current(feed, render: RenderMock, wait: 50) == {:error, :rendering}
      read = fn -> DomainFeed.current(feed, render: RenderMock, wait: 50) end
      assert {:ok, _current} = eventually(read, &match?({:ok, _current}, &1))
    end

    test "current renders a description once while readers wait for it", %{feed: feed} do
      _first = activated(feed, [graph(feed, "Bookkeeping")])
      assert DomainFeed.render_next() == {:rendered, :item}
      stub(RenderMock, :digest, fn -> "sha256:" <> String.duplicate("e", 64) end)
      test = self()

      expect(RenderMock, :document, 1, fn documents, budget ->
        send(test, {:rendering, self()})

        receive do
          :go -> RenderImpl.document(documents, budget)
        end
      end)

      read = fn -> DomainFeed.current(feed, render: RenderMock, wait: 5_000) end
      one = Task.async(read)
      assert_receive {:rendering, render}, 5_000
      other = Task.async(read)
      assert eventually(fn -> waits_on_a_render?(other.pid) end, & &1)
      send(render, :go)

      assert {:ok, current} = Task.await(one, 10_000)
      assert Task.await(other, 10_000) == {:ok, current}
    end

    # The registry's partition is held, so the registry still names the render when it ends.
    test "current answers unavailable when its render fails, while the registry names it", %{
      feed: feed
    } do
      _first = activated(feed, [graph(feed, "Bookkeeping")])
      assert DomainFeed.render_next() == {:rendered, :item}
      stub(RenderMock, :digest, fn -> "sha256:" <> String.duplicate("d", 64) end)

      stub(RenderMock, :document, fn _documents, _budget ->
        raise ArgumentError, "the renderer failed"
      end)

      partition = Process.whereis(Ehos.DomainFeed.Renders.PIDPartition0)
      :ok = :sys.suspend(partition)

      try do
        capture_log(fn ->
          assert DomainFeed.current(feed, render: RenderMock) == {:error, :unavailable}
        end)
      after
        :ok = :sys.resume(partition)
      end
    end

    test "current keeps no description larger than the role may answer", %{feed: feed} do
      described = activated(feed, [graph(feed, "Bookkeeping")])
      assert DomainFeed.render_next() == {:rendered, :item}
      stub(RenderMock, :digest, &RenderImpl.digest/0)

      stub(RenderMock, :document, fn documents, budget ->
        [part | _rest] = RenderImpl.document(documents, budget)
        [too_large(part)]
      end)

      assert DomainFeed.current(feed, render: RenderMock) == {:error, :unavailable}
      key = {described.id, RenderImpl.digest()}
      assert Cachex.get(Ehos.DomainFeed.Current, key) == {:ok, nil}
    end

    test "current keeps a heading, and not the document it was read from", %{feed: feed} do
      label = String.duplicate("Bookkeeping ", 10)
      _described = activated(feed, [graph(feed, label)])
      assert DomainFeed.render_next() == {:rendered, :item}

      assert {:ok, %{parts: parts}} = DomainFeed.current(feed)
      assert [heading] = for(%{scope: "context", heading: heading} <- parts, do: heading)
      assert :binary.referenced_byte_size(heading) == byte_size(heading)
    end

    # Every read of the catalog runs it, and the activations are never removed.
    test "current_items reads the activations of the feeds it is asked for alone", %{feed: feed} do
      test = self()
      handler = "current-items-#{System.unique_integer([:positive])}"

      :ok =
        :telemetry.attach(
          handler,
          [:ehos, :repo, :query],
          fn _event, _measured, meta, _config ->
            if self() == test, do: send(test, {:query, meta.query, meta.params})
          end,
          nil
        )

      on_exit(fn -> :telemetry.detach(handler) end)
      _items = DomainFeed.current_items([{feed.application_id, feed.environment_id}])
      assert_received {:query, sql, params}

      plan =
        Ehos.Repo.query!("EXPLAIN (GENERIC_PLAN, COSTS OFF) " <> sql, params).rows
        |> Enum.map(&hd/1)

      scans = activation_scans(plan)
      assert scans != [], Enum.join(plan, "\n")

      for [_scan | conditions] <- scans,
          do: assert(Enum.any?(conditions, &(&1 =~ "application_id")), Enum.join(plan, "\n"))
    end

    test "current answers rendering when as many renders as allowed run, and starts none", %{
      feed: feed
    } do
      _first = activated(feed, [graph(feed, "Bookkeeping")])
      assert DomainFeed.render_next() == {:rendered, :item}
      stub(RenderMock, :digest, fn -> "sha256:" <> String.duplicate("f", 64) end)
      expect(RenderMock, :document, 0, &RenderImpl.document/2)
      tasks = start_supervised!({Task.Supervisor, max_children: 1})
      {:ok, _busy} = Task.Supervisor.start_child(tasks, fn -> Process.sleep(:infinity) end)

      assert DomainFeed.current(feed, render: RenderMock, current_tasks: tasks) ==
               {:error, :rendering}
    end
  end

  property "items are served in the order of their activations, each that changed the business",
           %{feed: %{administrator: administrator}} do
    check all labels <- list_of(member_of([nil, "One", "Two", "Three"]), max_length: 6),
              max_runs: 8 do
      feed = feed(administrator)

      activations =
        for label <- labels,
            do: {label, activated(feed, if(label, do: [graph(feed, label)], else: []))}

      _outcomes = rendered_all()
      assert {:ok, %{items: items}} = DomainFeed.page(feed, nil, 50)

      assert Enum.map(items, &{&1.item, &1.kind}) ==
               activations |> changed() |> Enum.map(&item(feed, &1)) |> kinds()
    end
  end

  defp too_large(part) do
    markdown = String.duplicate("a", DomainFeed.max_answer_bytes())
    %{part | markdown: markdown, bytes: byte_size(markdown)}
  end

  # `parts`, the first with a zero byte in its text, which PostgreSQL holds in no text.
  defp refused_by_the_database([part | rest]), do: [%{part | markdown: <<0>>} | rest]

  # `graph` with two relations of one id, which EHOS keeps and the renderer refuses.
  defp twice(graph) do
    partnership = %{"id" => "partnership:twice", "from" => "context:a", "to" => "context:b"}
    put_in(graph, ["relations", "partnership"], [partnership, partnership])
  end

  # A contract's document with 2,750 rules, each labelled `rule` and its number, near the largest
  # document EHOS takes. Each label is longer than 64 bytes: sent to another process, a string of
  # that length counts there as the whole text it was decoded from.
  defp largest_contract(rule) do
    ledger_contract_graph("ledger.bookkeeping", fn graph ->
      [invariant | _rest] = graph["nodes"]["invariant"]

      rules =
        for n <- 1..2_750 do
          name = "rule_#{n}"

          %{
            invariant
            | "id" => "invariant:ledger.bookkeeping:unit:copy:#{name}",
              "name" => name,
              "label" => "#{rule} #{n} is kept #{String.duplicate("as the ledger says ", 10)}"
          }
        end

      put_in(graph, ["nodes", "invariant"], graph["nodes"]["invariant"] ++ rules)
    end)
  end

  # The activations that change the description: one with documents other than the last described.
  defp changed(activations) do
    {changed, _last} =
      Enum.flat_map_reduce(activations, nil, fn
        {nil, _activation}, last -> {[], last}
        {last, _activation}, last -> {[], last}
        {label, activation}, _last -> {[activation], label}
      end)

    changed
  end

  defp term(text, definition),
    do: %{
      "text" => text,
      "definition" => definition,
      "source" => nil,
      "avoid" => [],
      "translations" => []
    }

  # `module` and each module of the renderer it calls, and those they call, from their compiled
  # code.
  defp reached(module, seen \\ MapSet.new()) do
    if MapSet.member?(seen, module) do
      seen
    else
      {:ok, {^module, [imports: imports]}} = :beam_lib.chunks(:code.which(module), [:imports])

      imports
      |> Enum.map(fn {callee, _function, _arity} -> callee end)
      |> Enum.filter(&renderer?/1)
      |> Enum.reduce(MapSet.put(seen, module), &reached/2)
    end
  end

  defp renderer?(module),
    do: module |> Atom.to_string() |> String.starts_with?("Elixir.EhosContract.GraphRenderer.")

  defp kinds([]), do: []
  defp kinds([first | rest]), do: [{first, "full"} | Enum.map(rest, &{&1, "change"})]

  defp summary(page),
    do: Enum.map(page.items, &{&1.item, &1.kind, &1.fromVersion, &1.toVersion, &1.since})

  defp rendered_all(outcomes \\ []) do
    case DomainFeed.render_next() do
      :none -> Enum.reverse(outcomes)
      {:rendered, outcome} -> rendered_all([outcome | outcomes])
    end
  end

  # An activation numbered `id`, as one that committed later than its number says.
  defp activated_as(feed, documents, id) do
    deployment = deployment(feed, documents)

    Repo.insert!(%Activation{
      id: id,
      deployment_id: deployment.id,
      application_id: feed.application_id,
      environment_id: feed.environment_id,
      image: deployment.image,
      graph: true,
      activated_at: DateTime.utc_now()
    })
  end

  # Whether `reader` waits on a render, its own or another reader's, which the render's end tells.
  defp waits_on_a_render?(reader) do
    renders =
      for tasks <- [Ehos.DomainFeed.CurrentTasks, Ehos.DomainFeed.Tasks],
          render <- Task.Supervisor.children(tasks),
          do: render

    # Its monitors can hold a port as well as processes.
    {:monitors, monitors} = Process.info(reader, :monitors)
    Enum.any?(renders, &({:process, &1} in monitors))
  end

  # Each node of `plan` that scans the activations: its first line, then its conditions.
  defp activation_scans(plan) do
    plan
    |> Enum.chunk_while(
      [],
      fn line, node ->
        if node != [] and line =~ "->",
          do: {:cont, Enum.reverse(node), [line]},
          else: {:cont, [line | node]}
      end,
      &{:cont, Enum.reverse(&1), []}
    )
    |> Enum.filter(fn [head | _conditions] -> head =~ ~r/Scan .*on domain_activations/ end)
  end

  # What `fun` answers once `done?` holds of it, or after 5 seconds.
  defp eventually(fun, done?, attempts \\ 250) do
    result = fun.()

    if done?.(result) or attempts == 0 do
      result
    else
      Process.sleep(20)
      eventually(fun, done?, attempts - 1)
    end
  end
end
