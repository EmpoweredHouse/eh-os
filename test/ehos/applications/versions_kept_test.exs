defmodule Ehos.Applications.VersionsKeptTest do
  # #1620, D-41: the hosts and the events a manifest version names are read from it once on a
  # node, since a version never changes, and the poller, the landscape and a promotion's reader
  # check ask for them again and again.
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.{ManifestVersion, VersionInForce, VersionsKept}
  alias Ehos.Deployments

  @moduletag evidence: "D-135"

  @image "ghcr.io/acme/invoice-pdf@sha256:" <> String.duplicate("a", 64)

  setup :verify_on_exit!

  defp hosts_of(ids), do: Map.new(ids, &{&1, ["#{&1}.example.com:443"]})

  defp read(ids) do
    send(self(), {:read, ids})
    hosts_of(ids)
  end

  describe "a table" do
    setup do
      name = :"versions_kept_#{System.unique_integer([:positive])}"
      start_supervised!({VersionsKept, name: name})
      %{name: name}
    end

    test "reads only the versions it does not keep", c do
      assert VersionsKept.kept(:hosts, ["a", "b"], &read/1, name: c.name) == hosts_of(["a", "b"])
      assert_received {:read, ["a", "b"]}

      assert VersionsKept.kept(:hosts, ["a", "c"], &read/1, name: c.name) == hosts_of(["a", "c"])
      assert_received {:read, ["c"]}

      assert VersionsKept.kept(:hosts, ["b", "c"], &read/1, name: c.name) == hosts_of(["b", "c"])
      refute_received {:read, _ids}
    end

    test "keeps none of a read of more versions than it keeps", c do
      ids = for n <- 1..4097, do: "v#{n}"
      assert VersionsKept.kept(:hosts, ids, &hosts_of/1, name: c.name) == hosts_of(ids)
      assert :ets.info(c.name, :size) == 0
    end

    test "reads nothing for no version", c do
      assert VersionsKept.kept(:hosts, [], &read/1, name: c.name) == %{}
      refute_received {:read, _ids}
    end
  end

  test "reads every version while its table is not there" do
    assert VersionsKept.kept(:hosts, ["a"], &read/1, name: :no_such_table) == hosts_of(["a"])
    assert_received {:read, ["a"]}
  end

  test "the hosts in force are read from a version's manifest once, and from a new one" do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    environment = environment_fixture()

    Ehos.Deployments.ClusterMock
    |> stub(:apply_application, fn _name -> :ok end)
    |> stub(:apply_deployment, fn _spec -> :ok end)

    name = "invoice-pdf-#{System.unique_integer([:positive])}"

    {:ok, _deployment} =
      Deployments.deploy(admin, environment, @image, service(name, "a.example.net"))

    service = Applications.get_application_by_name(name)
    pair = {service.id, environment.id}

    assert Applications.egress_in_force([pair]) == %{pair => ["a.example.net:443"]}

    # A version never changes; were it read again, this manifest could not be read at all.
    in_force =
      from v in ManifestVersion,
        join: f in VersionInForce,
        on: f.manifest_version_id == v.id,
        where: f.application_id == ^service.id

    canonical = Repo.one!(from v in in_force, select: v.canonical)
    Repo.update_all(in_force, set: [canonical: Jason.encode!(%{"needs" => %{}})])

    assert Applications.egress_in_force([pair]) == %{pair => ["a.example.net:443"]}

    # The next deployment reads the version in force as it was.
    Repo.update_all(in_force, set: [canonical: canonical])

    {:ok, _deployment} =
      Deployments.deploy(admin, environment, @image, service(name, "b.example.net"))

    assert Applications.egress_in_force([pair]) == %{pair => ["b.example.net:443"]}
  end

  # D-41: the events of a version, kept apart from its hosts, read from its manifest once.
  @tag evidence: "D-41"
  test "the events in force are read from a version's manifest once" do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    environment = environment_fixture()

    Ehos.Deployments.ClusterMock
    |> stub(:apply_application, fn _name -> :ok end)
    |> stub(:apply_deployment, fn _spec -> :ok end)

    default_binding_fixture(environment, resource_fixture(serves: :non_production))
    name = "issuer-#{System.unique_integer([:positive])}"

    manifest =
      File.read!("test/support/fixtures/manifests/ledger.v2.json")
      |> Jason.decode!()
      |> rename_manifest_v2(name)
      |> Map.put("schema", "ehos.manifest/v10")
      |> put_in(["offers", "publishes"], [%{"name" => "#{name}.issued.v1", "fields" => []}])

    {:ok, _deployment} = Deployments.deploy(admin, environment, @image, Jason.encode!(manifest))
    issuer = Applications.get_application_by_name(name)

    expected = [
      %{
        application_id: issuer.id,
        application: name,
        publishes: [%{name: "#{name}.issued.v1", fields: [], idempotent_on: []}],
        subscribes: []
      }
    ]

    assert Applications.events_in_force(environment.id, [issuer.id]) == expected

    # Kept by the version's id, so the next read takes it from the node's table: read here rather
    # than by changing the manifest and reading again, since any test may empty the shared table.
    version_id =
      Repo.one!(
        from f in VersionInForce,
          where: f.application_id == ^issuer.id,
          select: f.manifest_version_id
      )

    assert :ets.lookup(VersionsKept, {:events, version_id}) == [
             {{:events, version_id},
              %{
                publishes: [%{name: "#{name}.issued.v1", fields: [], idempotent_on: []}],
                subscribes: []
              }}
           ]
  end

  test "keeps a version's hosts and its events apart" do
    name = :"versions_kept_#{System.unique_integer([:positive])}"
    start_supervised!({VersionsKept, name: name})

    assert VersionsKept.kept(:hosts, ["a"], &read/1, name: name) == hosts_of(["a"])
    events = fn ids -> Map.new(ids, &{&1, %{publishes: [], subscribes: []}}) end

    assert VersionsKept.kept(:events, ["a"], events, name: name) == events.(["a"])
    assert VersionsKept.kept(:hosts, ["a"], &read/1, name: name) == hosts_of(["a"])
  end

  defp service(name, host) do
    Jason.encode!(%{
      "schema" => "ehos.manifest/v9",
      "ehos_yaml" => "ehos.yaml/v8",
      "kind" => "service",
      "application" => name,
      "serves" => [%{"name" => "http", "port" => 8080}],
      "health" => %{"port" => 8081, "ready" => "/ready", "live" => "/live"},
      "needs" => %{"egress" => [%{"host" => host}]}
    })
  end
end
