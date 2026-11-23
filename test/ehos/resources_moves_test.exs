defmodule Ehos.ResourcesMovesTest do
  # D-170, D-187: what the chart's list would move of the databases that resource bindings name,
  # which the check before an upgrade and the register refuse. Not async: the last test drops a
  # column of resources inside its transaction, as a database of a version before it holds, which
  # would hold every other test's query of that table until it ends.
  use Ehos.DataCase, async: false

  import Ehos.AuthorityFixtures
  import Ehos.ResourcesFixtures

  alias Ehos.Resources

  @moduletag evidence: "D-170"

  defp bound(attrs) do
    resource = resource_fixture(attrs)
    default_binding_fixture(environment_fixture(%{type: "production"}), resource)
    resource
  end

  defp instance(name),
    do: %{name: name, kind: "postgres", provider: "cloudnativepg", version: 18}

  defp outside(name, host \\ "billing-db.example.com"),
    do: %{
      name: name,
      kind: "postgres",
      provider: "external",
      version: 17,
      host: host,
      port: 5432,
      database: "apps"
    }

  test "names what the list moves, and what it takes away outside, and nothing else" do
    kept = bound(%{provider: "external"}).name
    moved = bound(%{provider: "external"}).name
    gone = bound(%{provider: "external"}).name
    left = bound(%{}).name
    unbound = resource_fixture(%{provider: "external"}).name

    assert Resources.moves([
             outside(kept),
             outside(moved, "billing-db2.example.com"),
             instance("new-#{System.unique_integer([:positive])}")
           ]) == [moved, gone]

    # An instance the list leaves out stays, as its Cluster does; an unbound one may go.
    refute left in Resources.moves([])
    refute unbound in Resources.moves([])
  end

  # #1637: a name moved from the instances' list to the databases outside the installation.
  test "names an instance a binding names that the list gives as outside the installation" do
    name = bound(%{}).name

    assert Resources.moves([outside(name)]) == [name]
  end

  # D-192: a database marked gone while a live environment is bound to it would drop nothing of
  # that environment's when it goes; a removed environment's binding is what the mark lets go.
  test "names a database marked gone that a binding of a live environment names, and no other" do
    live = bound(%{provider: "external"}).name
    removed = resource_fixture(%{provider: "external"})
    environment = environment_fixture(%{type: "production"})
    default_binding_fixture(environment, removed)
    Repo.update!(Ecto.Changeset.change(environment, removed_at: DateTime.utc_now(:second)))
    unbound = resource_fixture(%{provider: "external"}).name

    entries =
      for name <- [live, removed.name, unbound], do: Map.put(outside(name), :gone, true)

    assert Resources.gone_bound(entries) == [live]
    assert Resources.gone_bound([outside(live)]) == []
  end

  # The check before an upgrade runs against the database of the version before, whose migrations
  # have not added the location: every resource there is an instance.
  test "reads a database from before the location, where only a provider's change moves one" do
    name = bound(%{}).name
    Repo.query!("ALTER TABLE resources DROP CONSTRAINT location_of_external")
    Repo.query!("ALTER TABLE resources DROP COLUMN host, DROP COLUMN port, DROP COLUMN database")

    assert Resources.moves([instance(name)]) == []
    assert Resources.moves([outside(name)]) == [name]
  end

  # D-187: an upgrade that may be there to repair EHOS's database is not held by the check; only
  # a list that moves something is.
  test "the check before an upgrade says it did not check a database with no register yet" do
    Repo.query!("ALTER TABLE resources RENAME TO resources_not_yet")

    assert ExUnit.CaptureIO.capture_io(fn -> assert Ehos.Release.refuse_moves([]) == :ok end) ==
             "The chart's data resources were not checked before the upgrade: the database " <>
               "holds no register yet. bin/migrate checks them before the new governance plane " <>
               "starts.\n"
  end
end
