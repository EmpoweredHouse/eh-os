defmodule Ehos.DomainActivationsTest do
  # The activations the domain feed is made of (D-EI): recorded in the transaction that activates a
  # deployment in production, in commit order, and by the backfill for one active before. Two
  # transactions have to see each other in some: see Ehos.Unboxed.
  use Ehos.DataCase, async: false

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ClusterMocks
  import Ehos.DomainFeedFixtures
  import Hammox

  import Ehos.Unboxed,
    only: [
      await_waiting_on_lock: 3,
      committed_person: 2,
      remove_application: 1,
      remove_environment: 1,
      remove_on_exit: 1
    ]

  alias Ehos.Deployments
  alias Ehos.Deployments.Deployment
  alias Ehos.DomainFeed
  alias Ehos.DomainFeed.Activation

  @moduletag evidence: "D-EI"
  # The deployments here carry no spec the poller's pass can write again, so its steps after the
  # comparisons log, for a pair that did not move, that they could not run.
  @moduletag :capture_log

  setup {Ehos.Unboxed, :global_bindings_lock}
  setup :set_mox_global
  setup :verify_on_exit!

  setup do
    mock_apply_application_ok()
    mock_apply_deployment_ok()
    :ok
  end

  describe "in the sandbox" do
    setup do
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")
      %{feed: feed(administrator)}
    end

    test "an activation in production is recorded in the transaction that makes it", %{feed: feed} do
      activating = deployment(feed, [graph(feed, "Bookkeeping")], :activating)
      :ok = DomainFeed.subscribe()

      assert [%Deployment{state: :active} = active] =
               Deployments.reconcile(available(activating), pending_after: 30_000)

      assert_received {DomainFeed, :activated}

      assert [activation] = Repo.all(from a in Activation, where: a.deployment_id == ^active.id)

      assert Map.take(activation, [
               :application_id,
               :environment_id,
               :image,
               :graph,
               :activated_at,
               :backfilled
             ]) ==
               %{
                 application_id: feed.application_id,
                 environment_id: feed.environment_id,
                 image: active.image,
                 graph: true,
                 activated_at: active.updated_at,
                 backfilled: false
               }
    end

    test "none is recorded for a deployment that fails or is not in production", %{feed: feed} do
      ephemeral = environment_fixture()
      elsewhere = deployment(%{feed | environment_id: ephemeral.id}, [], :activating)
      failed = deployment(feed, [], :failed)

      assert [%Deployment{state: :active}] =
               Deployments.reconcile(available(elsewhere), pending_after: 30_000)

      assert Deployments.reconcile(available(failed), pending_after: 30_000) == []
      assert DomainFeed.activated([elsewhere.id, failed.id]) == MapSet.new()
    end

    test "the backfill records each deployment active in production with none, once", %{
      feed: feed
    } do
      active = deployment(feed, [])
      _elsewhere = deployment(%{feed | environment_id: environment_fixture().id}, [])
      removed = environment_fixture(%{type: "production"})
      _gone = deployment(%{feed | environment_id: removed.id}, [])
      Repo.update!(Ecto.Changeset.change(removed, removed_at: DateTime.utc_now(:second)))
      :ok = DomainFeed.subscribe()

      assert Deployments.backfill_activations() == 1
      assert_received {DomainFeed, :activated}
      assert Deployments.backfill_activations() == 0

      assert [activation] =
               Repo.all(from a in Activation, where: a.application_id == ^feed.application_id)

      assert {activation.deployment_id, activation.activated_at, activation.backfilled} ==
               {active.id, nil, true}
    end
  end

  describe "two transactions at once" do
    setup do
      suffix = binary_part(Ecto.UUID.generate(), 0, 8)
      name = "activations#{suffix}"
      environment = "activations-#{suffix}"

      people =
        remove_on_exit(fn _people ->
          remove_application(name)
          remove_environment(environment)
        end)

      feed =
        Ehos.Unboxed.run(fn ->
          administrator = committed_person(people, person_fixture())
          bind_role(administrator, "ehos.administrator")
          feed(administrator, name, environment)
        end)

      %{feed: feed}
    end

    test "a later deployment activated first leaves the earlier one superseded, unrecorded", %{
      feed: feed
    } do
      [earlier, later] =
        Ehos.Unboxed.run(fn -> for _ <- 1..2, do: deployment(feed, [], :activating) end)

      holder =
        Ehos.Unboxed.hold(fn ->
          Deployments.reconcile(available(later), pending_after: 30_000)
        end)

      {activating, backend} =
        Ehos.Unboxed.async(fn ->
          Deployments.reconcile(available(earlier), pending_after: 30_000)
        end)

      await_waiting_on_lock(activating, backend, "transactionid")
      Ehos.Unboxed.commit(holder)

      assert Task.await(activating) == []
      assert recorded(feed) == [later.id]
    end

    test "an earlier deployment activated first is recorded before the later one", %{feed: feed} do
      [earlier, later] =
        Ehos.Unboxed.run(fn -> for _ <- 1..2, do: deployment(feed, [], :activating) end)

      holder =
        Ehos.Unboxed.hold(fn ->
          Deployments.reconcile(available(earlier), pending_after: 30_000)
        end)

      {activating, backend} =
        Ehos.Unboxed.async(fn ->
          Deployments.reconcile(available(later), pending_after: 30_000)
        end)

      await_waiting_on_lock(activating, backend, "transactionid")
      Ehos.Unboxed.commit(holder)

      assert [%Deployment{state: :active}, %Deployment{state: :superseded}] =
               Task.await(activating)

      assert recorded(feed) == [earlier.id, later.id]
    end

    # The earlier deployment's transaction holds its row, as its activation does, and has not
    # recorded the activation yet when the later one's starts.
    test "the later deployment is recorded after the one it waits to supersede", %{feed: feed} do
      [earlier, later] =
        Ehos.Unboxed.run(fn -> for _ <- 1..2, do: deployment(feed, [], :activating) end)

      {activating_earlier, _backend} =
        Ehos.Unboxed.async(fn -> Repo.transact(fn -> activated_when_told(feed, earlier) end) end)

      earlier_id = earlier.id
      assert_receive {:row_held, ^earlier_id, holder}, 5_000

      {activating_later, backend} =
        Ehos.Unboxed.async(fn ->
          Deployments.reconcile(available(later), pending_after: 30_000)
        end)

      await_waiting_on_lock(activating_later, backend, "transactionid")
      send(holder, :record)

      assert Task.await(activating_earlier) == {:ok, :inserted}

      assert [%Deployment{state: :active}, %Deployment{state: :superseded}] =
               Task.await(activating_later)

      assert recorded(feed) == [earlier.id, later.id]
    end

    test "a backfill waits for an activation that supersedes its deployment, and records nothing",
         %{
           feed: feed
         } do
      [active, later] =
        Ehos.Unboxed.run(fn ->
          [deployment(feed, [], :active), deployment(feed, [], :activating)]
        end)

      holder =
        Ehos.Unboxed.hold(fn ->
          Deployments.reconcile(available(later), pending_after: 30_000)
        end)

      {backfill, backend} = Ehos.Unboxed.async(fn -> Deployments.backfill_activations() end)

      await_waiting_on_lock(backfill, backend, "transactionid")
      Ehos.Unboxed.commit(holder)

      assert is_integer(Task.await(backfill))
      assert recorded(feed) == [later.id]

      refute MapSet.member?(
               Ehos.Unboxed.run(fn -> DomainFeed.activated([active.id]) end),
               active.id
             )
    end
  end

  # Makes `deployment` active, says so to the test, and records its activation once told `:record`.
  defp activated_when_told(feed, deployment) do
    {1, _} =
      Repo.update_all(from(d in Deployment, where: d.id == ^deployment.id), set: [state: :active])

    test = hd(Process.get(:"$callers"))
    send(test, {:row_held, deployment.id, self()})
    assert_receive :record, 5_000

    {:ok,
     DomainFeed.activate(%{
       deployment_id: deployment.id,
       application_id: feed.application_id,
       environment_id: feed.environment_id,
       image: deployment.image,
       graph: false,
       activated_at: DateTime.utc_now(),
       backfilled: false
     })}
  end

  # The deployments of `feed` recorded as activated, in the feed's order.
  defp recorded(feed) do
    Ehos.Unboxed.run(fn ->
      Repo.all(
        from a in Activation,
          where: a.application_id == ^feed.application_id,
          order_by: a.id,
          select: a.deployment_id
      )
    end)
  end

  # The object as the API server returns it, its status saying that `deployment` is available,
  # running its digest.
  defp available(%Deployment{} = deployment) do
    %{
      deployment.object => %{
        "metadata" => %{"name" => deployment.object, "generation" => 1},
        "spec" => deployment.spec,
        "status" => %{
          "deployment" => deployment.id,
          "image" => deployment.image_digest,
          "conditions" => [%{"type" => "Available", "status" => "True", "reason" => "Available"}]
        }
      }
    }
  end
end
