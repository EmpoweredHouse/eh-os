defmodule Ehos.Deployments.GrantTimesTest do
  # D-226's Confirmation, for the governance plane: since when each grant of a subscription is in
  # force, kept across the versions put in force in an environment, and written into each write of
  # the subscriber's EhosDeployment, by a decision and by the poller alike. That the operator starts
  # a durable consumer there is Ehos.Operator.Nats.StreamsTest's.
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Ehos.ClusterMocks
  import ExUnit.CaptureLog
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.SubscriptionGrant
  alias Ehos.Deployments
  alias Ehos.Deployments.Cluster
  alias Ehos.Deployments.Deployment

  @moduletag evidence: "D-226"

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  setup do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    target = environment_fixture()
    default_binding_fixture(target, resource_fixture(serves: :non_production))
    mock_apply_application_ok()

    test = self()

    stub(Ehos.Deployments.ClusterMock, :apply_deployment, fn spec ->
      send(test, {:applied, spec})
      :ok
    end)

    unique = System.unique_integer([:positive])
    publisher = "pub#{unique}"
    subscriber = "sub#{unique}"
    admin = Scope.for_person(administrator)

    {:ok, _deployment} =
      Deployments.deploy(admin, target, @image, Jason.encode!(manifest(publisher, true, [])))

    %{
      admin: admin,
      target: target,
      subscriber: subscriber,
      event: "#{publisher}.entry_recorded.v1",
      books: "#{subscriber}.books:inbox:read",
      audit: "#{subscriber}.audit:inbox:read"
    }
  end

  test "a version that keeps a grant keeps its time, and one that adds a grant gives it a new time",
       c do
    first = deploy(c, [c.books])
    kept = grants(first)[{c.event, c.books}]

    second = deploy(c, [c.books, c.audit])
    grants = grants(second)

    assert grants[{c.event, c.books}] == kept
    assert DateTime.after?(grants[{c.event, c.audit}], kept)
  end

  test "a version that grants a subscription again after a version without it gives a new time",
       c do
    first = deploy(c, [c.books])
    given = grants(first)[{c.event, c.books}]

    without = deploy(c, [])
    assert grants(without) == %{}

    again = deploy(c, [c.books])
    assert DateTime.after?(grants(again)[{c.event, c.books}], given)
  end

  # D-228: as when an older governance plane put another version in force and then this one again,
  # writing the version in force and not the grants: the database counts both changes.
  test "a version put in force again by a write that leaves the grants gives a new time, later than the old",
       c do
    first = deploy(c, [c.books])
    given = grants(first)[{c.event, c.books}]
    :ok = put_by_another_writer(first)

    again = deploy(c, [c.books])
    assert DateTime.after?(grants(again)[{c.event, c.books}], given)
  end

  test "a grant given, revoked and given again within one second starts one second after its last",
       c do
    first = deploy(c, [c.books])
    given = grants(first)[{c.event, c.books}]

    _without = deploy(c, [])

    assert %SubscriptionGrant{revoked: true, since: ^given} =
             Repo.one!(
               from g in SubscriptionGrant, where: g.application_id == ^first.application_id
             )

    # A revoked grant takes each later count from the put alone, before any write of the object,
    # so that only another writer's change makes it stale.
    later = deploy(c, [c.audit], "b")
    version = Repo.get!(Applications.ManifestVersion, first.manifest_version_id)
    {:ok, _activation} = Applications.put_version_in_force(c.admin, version, c.target)

    writes =
      Repo.one!(
        from f in Applications.VersionInForce,
          where: f.application_id == ^later.application_id and f.environment_id == ^c.target.id,
          select: f.writes
      )

    assert %SubscriptionGrant{writes: ^writes} =
             Repo.one!(
               from g in SubscriptionGrant,
                 where:
                   g.application_id == ^first.application_id and g.engine_consumer == ^c.audit
             )

    again = deploy(c, [c.books])
    assert DateTime.diff(grants(again)[{c.event, c.books}], given, :microsecond) >= 1_000_000
  end

  test "the writer of the object gives a new time to a grant another writer's change may have broken",
       c do
    first = deploy(c, [c.books])
    given = grants(first)[{c.event, c.books}]
    :ok = put_by_another_writer(first)

    assert grants(first) == %{}

    grant = {c.event, c.books}

    assert %{^grant => since} =
             Applications.grants_current(first.application_id, first.environment_id)

    assert DateTime.after?(since, given)
    assert grants(first)[{c.event, c.books}] == since

    # Once written, the count matches, and the time holds.
    assert Applications.grants_current(first.application_id, first.environment_id) ==
             %{{c.event, c.books} => since}
  end

  # As when a governance plane of D-226 put the version back in force: it gives the grant again with
  # its own time, and does not know the mark.
  test "a revoked grant an older governance plane gave again is in force, and takes a new time when written",
       c do
    first = deploy(c, [c.books])
    _without = deploy(c, [])
    :ok = put_by_another_writer(first)
    old_time = DateTime.utc_now()

    {1, _} =
      Repo.update_all(
        from(g in SubscriptionGrant, where: g.application_id == ^first.application_id),
        set: [since: old_time, manifest_version_id: first.manifest_version_id]
      )

    assert grants(first) == %{}

    grant = {c.event, c.books}

    assert %{^grant => since} =
             Applications.grants_current(first.application_id, first.environment_id)

    assert DateTime.after?(since, old_time)
  end

  # D-228: another writer put in force a version without one of the grants; the writer of the
  # object revokes that grant rather than give it a time, so a later put of this plane starts it
  # again later.
  test "the writer of the object revokes a grant another writer's version does not subscribe with",
       c do
    without_books = deploy(c, [c.audit], "b")
    both = deploy(c, [c.books, c.audit], "c")
    given = grants(both)[{c.event, c.books}]
    :ok = put_by_writer(both, [without_books.manifest_version_id])

    current = Applications.grants_current(both.application_id, both.environment_id)
    assert Map.keys(current) == [{c.event, c.audit}]

    assert %SubscriptionGrant{revoked: true} =
             Repo.one!(
               from g in SubscriptionGrant,
                 where: g.application_id == ^both.application_id and g.engine_consumer == ^c.books
             )

    again = deploy(c, [c.books, c.audit], "d")
    assert DateTime.diff(grants(again)[{c.event, c.books}], given, :microsecond) >= 1_000_000
  end

  # D-228: a grant revoked by this plane, and given again by another writer with a version other
  # than the one that last carried it.
  test "the writer of the object gives a new time to a revoked grant another writer's version gives again",
       c do
    books = deploy(c, [c.books], "b")
    _both = deploy(c, [c.books, c.audit], "c")
    audit_only = deploy(c, [c.audit], "d")
    :ok = put_by_writer(audit_only, [books.manifest_version_id])

    grant = {c.event, c.books}

    assert %{^grant => _since} =
             Applications.grants_current(audit_only.application_id, audit_only.environment_id)
  end

  test "a removal of the version in force drops the grants' times", c do
    deployment = deploy(c, [c.books])
    :ok = Applications.drop_in_force([deployment.application_id], c.target)

    refute Repo.exists?(
             from g in SubscriptionGrant, where: g.application_id == ^deployment.application_id
           )
  end

  test "each write of the subscriber's object carries the grant's time, in whole seconds", c do
    deployment = deploy(c, [c.books])
    since = whole(grants(deployment)[{c.event, c.books}])

    assert_received {:applied, %{"application" => subscriber} = written}
                    when subscriber == c.subscriber

    assert granted(written) == [%{"consumer" => c.books, "since" => since}]

    # A release writes the object again with the same time.
    release = deploy(c, [c.books], "b")
    assert_received {:applied, %{"deployment" => id} = released} when id == release.id
    assert granted(released) == [%{"consumer" => c.books, "since" => since}]
  end

  test "the poller writes the grants' times into an object that carries none", c do
    deployment = deploy(c, [c.books])
    since = whole(grants(deployment)[{c.event, c.books}])
    flush_applied()

    object = %{
      "metadata" => %{"name" => deployment.object, "generation" => 1},
      "spec" => deployment.spec,
      "status" => %{
        "deployment" => deployment.id,
        "image" => deployment.image_digest,
        "conditions" => [
          %{"type" => "Available", "status" => "True", "reason" => "Available"},
          %{"type" => "Progressing", "status" => "True", "reason" => "NewReplicaSetAvailable"}
        ]
      }
    }

    # The first pass activates the deployment; the next writes the object again.
    [_active] = Deployments.reconcile(%{deployment.object => object}, pending_after: 30_000)
    refute_received {:applied, _spec}
    [] = Deployments.reconcile(%{deployment.object => object}, pending_after: 30_000)

    assert_received {:applied, %{"deployment" => id} = written} when id == deployment.id
    assert granted(written) == [%{"consumer" => c.books, "since" => since}]

    # An object that carries the time is left as it is.
    carried = put_in(object["spec"], written)
    _moved = Deployments.reconcile(%{deployment.object => carried}, pending_after: 30_000)
    refute_received {:applied, _spec}
  end

  # D-228: the object carries the time another writer's change may have broken, as one an older
  # governance plane wrote; the poller writes it again, with a new time.
  test "the poller gives a new time to a grant another writer's change may have broken", c do
    deployment = deploy(c, [c.books])
    flush_applied()

    [_active] =
      Deployments.reconcile(%{deployment.object => object(deployment, nil)},
        pending_after: 30_000
      )

    [] =
      Deployments.reconcile(%{deployment.object => object(deployment, nil)},
        pending_after: 30_000
      )

    assert_received {:applied, %{"deployment" => id} = carried} when id == deployment.id
    [%{"since" => old}] = granted(carried)
    :ok = put_by_another_writer(deployment)

    object = put_in(object(deployment, nil)["spec"], carried)
    [] = Deployments.reconcile(%{deployment.object => object}, pending_after: 30_000)

    assert_received {:applied, %{"deployment" => ^id} = written}
    [%{"since" => new}] = granted(written)
    assert new > old
  end

  # D-228: an older governance plane wrote the object without the times after it changed the version
  # in force; a stale grant and no time look alike in the spec, and the poller writes it again.
  test "the poller writes again an object without times whose grant another writer's change may have broken",
       c do
    deployment = deploy(c, [c.books])
    given = grants(deployment)[{c.event, c.books}]
    flush_applied()

    [_active] =
      Deployments.reconcile(%{deployment.object => object(deployment, nil)},
        pending_after: 30_000
      )

    :ok = put_by_another_writer(deployment)
    flush_applied()

    [] =
      Deployments.reconcile(%{deployment.object => object(deployment, nil)},
        pending_after: 30_000
      )

    assert_received {:applied, %{"deployment" => id} = written} when id == deployment.id
    [%{"since" => since}] = granted(written)
    {:ok, since, _offset} = DateTime.from_iso8601(since)
    assert DateTime.after?(since, given)

    # Once written, nothing is stale: an object that carries the time is left as it is.
    carried = put_in(object(deployment, nil)["spec"], written)
    [] = Deployments.reconcile(%{deployment.object => carried}, pending_after: 30_000)
    refute_received {:applied, _spec}
  end

  # Its writer decides stale grants only for a spec that subscribes: one that subscribes to nothing
  # is not written again on each pass for rows it leaves as they are.
  test "the poller writes no object again for stale grants of a version that subscribes to nothing",
       c do
    _first = deploy(c, [c.books])
    without = deploy(c, [], "b")
    flush_applied()

    _moved =
      Deployments.reconcile(%{without.object => object(without, nil)}, pending_after: 30_000)

    _moved =
      Deployments.reconcile(%{without.object => object(without, nil)}, pending_after: 30_000)

    :ok = put_by_another_writer(without)
    flush_applied()

    _moved =
      Deployments.reconcile(%{without.object => object(without, nil)}, pending_after: 30_000)

    refute_received {:applied, _spec}
  end

  # #2477: a definition of EhosDeployment from before the grants' times, as after a rollback of the
  # chart, drops them from each write; the annotation keeps what the governance plane wrote.
  test "the poller writes no object again that lacks only what its definition dropped", c do
    deployment = deploy(c, [c.books])
    flush_applied()

    [_active] =
      Deployments.reconcile(%{deployment.object => object(deployment, nil)},
        pending_after: 30_000
      )

    [] =
      Deployments.reconcile(%{deployment.object => object(deployment, nil)},
        pending_after: 30_000
      )

    assert_received {:applied, written}
    dropped = object(deployment, Cluster.written(written))

    log =
      capture_log(fn ->
        [] = Deployments.reconcile(%{deployment.object => dropped}, pending_after: 30_000)
        [] = Deployments.reconcile(%{deployment.object => dropped}, pending_after: 30_000)
      end)

    refute_received {:applied, _spec}
    assert [_once] = Regex.scan(~r/is not written again/, log)

    # Another value is written again: only a field a definition drops is taken as dropped.
    other =
      put_in(dropped, ["spec", "subscribes"], [
        %{"name" => "other.event.v1", "consumers" => [c.books]}
      ])

    [] = Deployments.reconcile(%{deployment.object => other}, pending_after: 30_000)
    assert_received {:applied, _spec}

    # So is one without a field every definition has.
    unsubscribed = put_in(dropped, ["spec", "subscribes"], [%{"name" => c.event}])
    [] = Deployments.reconcile(%{deployment.object => unsubscribed}, pending_after: 30_000)
    assert_received {:applied, _spec}
  end

  # As after a restore of the governance plane's database from an older backup: the definition
  # refuses a write that moves the time earlier.
  test "a write keeps the later time the object carries", c do
    deployment = deploy(c, [c.books])
    later = "2099-01-01T00:00:00Z"
    carried = Map.put(deployment.spec, "subscribes", [granted_entry(c, later)])

    expect(Ehos.Deployments.ClusterMock, :deployment_spec, fn object ->
      assert object == deployment.object
      {:ok, carried}
    end)

    release = deploy(c, [c.books], "c")
    assert_received {:applied, %{"deployment" => id} = written} when id == release.id
    assert granted(written) == [%{"consumer" => c.books, "since" => later}]
  end

  # The object of the active `deployment`, without the grants' times, its annotation `written`.
  defp object(deployment, written) do
    annotations = if written, do: %{Cluster.written_annotation() => written}, else: %{}

    %{
      "metadata" => %{
        "name" => deployment.object,
        "generation" => 1,
        "annotations" => annotations
      },
      "spec" => deployment.spec,
      "status" => %{
        "deployment" => deployment.id,
        "image" => deployment.image_digest,
        "conditions" => [
          %{"type" => "Available", "status" => "True", "reason" => "Available"},
          %{"type" => "Progressing", "status" => "True", "reason" => "NewReplicaSetAvailable"}
        ]
      }
    }
  end

  defp granted_entry(c, since),
    do: %{
      "name" => c.event,
      "consumers" => [c.books],
      "granted" => [%{"consumer" => c.books, "since" => since}]
    }

  # The subscriber subscribing with `consumers`, its image's digest ending in `digest`: a release
  # of the same version takes another.
  defp deploy(c, consumers, digest \\ "a") do
    manifest =
      manifest(c.subscriber, false, if(consumers == [], do: [], else: [{c.event, consumers}]))

    image = "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 63) <> digest

    {:ok, deployment} = Deployments.deploy(c.admin, c.target, image, Jason.encode!(manifest))
    Repo.reload!(deployment)
  end

  # `name`'s manifest at v10, publishing an event when `publishes?`, and subscribing to each event
  # of `subscribes` with its engine consumers.
  defp manifest(name, publishes?, subscribes) do
    @v2
    |> File.read!()
    |> Jason.decode!()
    |> rename_manifest_v2(name)
    |> Map.put("schema", "ehos.manifest/v10")
    |> put_in(
      ["offers", "publishes"],
      if(publishes?,
        do: [
          %{
            "name" => "#{name}.entry_recorded.v1",
            "fields" => [%{"name" => "entry_id", "type" => "string"}],
            "idempotent_on" => ["entry_id"]
          }
        ],
        else: []
      )
    )
    |> put_in(
      ["needs", "subscribes"],
      for({event, consumers} <- subscribes, do: %{"name" => event, "consumers" => consumers})
    )
  end

  defp grants(%Deployment{application_id: application, environment_id: environment}) do
    [{application, environment}]
    |> Applications.grants_in_force()
    |> Map.get({application, environment}, %{})
  end

  defp granted(spec), do: Enum.flat_map(spec["subscribes"] || [], &(&1["granted"] || []))

  # Rounded up to the next whole second, as the object carries it.
  defp whole(%DateTime{microsecond: {0, _}} = at),
    do: at |> DateTime.truncate(:second) |> DateTime.to_iso8601()

  defp whole(at),
    do: at |> DateTime.truncate(:second) |> DateTime.add(1) |> DateTime.to_iso8601()

  # Another version put in force and then this one again, by a writer that touches neither the
  # grants nor the count, as a governance plane before D-228 does.
  defp put_by_another_writer(%Deployment{} = deployment) do
    other =
      Repo.one!(
        from v in Applications.ManifestVersion,
          where: v.id != ^deployment.manifest_version_id,
          limit: 1,
          select: v.id
      )

    put_by_writer(deployment, [other, deployment.manifest_version_id])
  end

  # `versions` put in force in turn where `deployment` is, by a writer that touches neither the
  # grants nor the count.
  defp put_by_writer(%Deployment{} = deployment, versions) do
    for version <- versions do
      {1, _} =
        Repo.update_all(
          from(f in Applications.VersionInForce,
            where:
              f.application_id == ^deployment.application_id and
                f.environment_id == ^deployment.environment_id
          ),
          set: [manifest_version_id: version]
        )
    end

    :ok
  end

  defp flush_applied do
    receive do
      {:applied, _spec} -> flush_applied()
    after
      0 -> :ok
    end
  end
end
