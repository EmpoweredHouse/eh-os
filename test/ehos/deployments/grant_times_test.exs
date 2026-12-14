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
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.SubscriptionGrant
  alias Ehos.Deployments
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

  # As when an older governance plane put another version in force between two writes of this one.
  test "a version in force that the grant's row does not name gives the grant a new time", c do
    first = deploy(c, [c.books])
    given = grants(first)[{c.event, c.books}]

    other =
      Repo.one!(
        from v in Applications.ManifestVersion,
          where: v.id != ^first.manifest_version_id,
          limit: 1,
          select: v.id
      )

    {1, _} =
      Repo.update_all(
        from(g in SubscriptionGrant, where: g.application_id == ^first.application_id),
        set: [manifest_version_id: other]
      )

    again = deploy(c, [c.books])
    assert DateTime.after?(grants(again)[{c.event, c.books}], given)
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

  defp flush_applied do
    receive do
      {:applied, _spec} -> flush_applied()
    after
      0 -> :ok
    end
  end
end
