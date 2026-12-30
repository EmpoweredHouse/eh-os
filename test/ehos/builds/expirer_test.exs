defmodule Ehos.Builds.ExpirerTest do
  # D-146 (#1032): a build no deployment names is removed 30 days after it was registered, or as its
  # ref's 51st unused one, oldest first, so pushes to one ref never remove another ref's; its graph
  # documents go with it unless something else keeps them. Each removal is the governance plane's
  # own decision, recorded as build.expire.
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.GraphDocumentFixtures
  import Ehos.MigrationsFixtures

  alias Ehos.Assistants.AssistantDocument
  alias Ehos.Audit.Event
  alias Ehos.Builds
  alias Ehos.Builds.{Build, Expirer}
  alias Ehos.Deployments.Deployment
  alias Ehos.EiExport.ExportDocument
  alias Ehos.Landscape.GraphDocument

  @moduletag evidence: "D-146"

  @now ~U[2026-10-27 12:00:00.000000Z]

  setup do
    person = person_fixture()
    bind_role(person, "ehos.administrator")
    name = "builds#{System.unique_integer([:positive])}"
    version = submit_manifest!(person, rename_manifest(manifest_fixture(), name))
    %{application_id: version.application_id, version: version, person: person, name: name}
  end

  defp build!(c, ref, registered_at, opts \\ []) do
    run_id = System.unique_integer([:positive])

    token =
      if ref,
        do: %{
          ref: ref,
          repository_id: 7,
          repository: "acme/office",
          run_id: run_id,
          run_attempt: 1
        },
        else: %{}

    Repo.insert!(
      struct(
        Build,
        Map.merge(
          %{
            application_id: c.application_id,
            image: "ghcr.io/acme/office@sha256:" <> String.duplicate("a", 64),
            image_digest: "sha256:" <> String.duplicate("a", 64),
            manifest: "{}",
            manifest_digest: "sha256:" <> String.duplicate("b", 64),
            bundle_digest: String.duplicate("c", 64),
            registered_by_id: Keyword.get(opts, :by, c.person.id),
            assistant_document_id: opts[:assistant] && opts[:assistant].id,
            ei_export_document_id: opts[:export] && opts[:export].id,
            registered_at: registered_at
          },
          token
        )
      )
    )
  end

  defp document!(c, digest) do
    document =
      Repo.insert!(%GraphDocument{
        application_id: c.application_id,
        digest: digest,
        kind: "domain",
        domain: "office",
        document: %{}
      })

    Repo.insert_all("graph_document_names", [
      %{graph_document_id: Ecto.UUID.dump!(document.id), publishes: true, name: "office.lent"}
    ])

    document
  end

  defp assistant!(c, digest),
    do:
      Repo.insert!(%AssistantDocument{
        application_id: c.application_id,
        digest: digest,
        document: %{}
      })

  defp export!(c, digest),
    do:
      Repo.insert!(%ExportDocument{
        application_id: c.application_id,
        digest: digest,
        document: %{},
        exported_views: 0
      })

  defp link!(build, document),
    do:
      Repo.insert_all("build_graph_documents", [
        %{build_id: Ecto.UUID.dump!(build.id), graph_document_id: Ecto.UUID.dump!(document.id)}
      ])

  # A deployment of the application that names `build`, as one made from it keeps it (#1037).
  defp named!(c, build) do
    environment = environment_fixture()

    Repo.insert!(%Deployment{
      application_id: c.application_id,
      environment_id: environment.id,
      manifest_version_id: c.version.id,
      image: build.image,
      image_digest: build.image_digest,
      manifest_digest: c.version.digest,
      authority_digest: c.version.authority_digest,
      names: [c.name],
      object: "#{c.name}-#{environment.name}",
      state: :active,
      spec: %{},
      build_id: build.id,
      deployed_by_id: c.person.id
    })
  end

  defp ago(days), do: DateTime.add(@now, -days, :day)
  defp kept?(build), do: Repo.get(Build, build.id) != nil

  test "removes an unused build past 30 days, and keeps a younger one", c do
    old = build!(c, "refs/heads/main", ago(31))
    young = build!(c, "refs/heads/main", ago(29))

    assert [{id, {:ok, 0}}] = Builds.expire_due(@now)
    assert id == old.id
    refute kept?(old)
    assert kept?(young)

    assert [%Event{outcome: :allowed, details: %{"build_id" => ^id, "ref" => "refs/heads/main"}}] =
             Repo.all(from e in Event, where: e.action == "build.expire")
  end

  # A build past its age and one past its ref's newest come from two queries, sorted together.
  test "removes the oldest first, by time and not by a date's fields", c do
    late_in_august = build!(c, "refs/heads/main", ~U[2026-08-31 10:00:00.000000Z])
    first_of_october = ~U[2026-10-01 00:00:00.000000Z]

    [crowded | _newer] =
      for n <- 0..50,
          do: build!(c, "refs/pull/7/merge", DateTime.add(first_of_october, n, :second))

    assert [{first, _}, {second, _}] = Builds.expire_due(@now, limit: 1)
    assert [first, second] == [late_in_august.id, crowded.id]
  end

  test "removes a ref's 51st unused build, oldest first, and no other ref's", c do
    oldest = build!(c, "refs/pull/7/merge", ago(10))
    newer = for n <- 1..50, do: build!(c, "refs/pull/7/merge", DateTime.add(ago(9), n, :second))
    mains = for n <- 1..3, do: build!(c, "refs/heads/main", DateTime.add(ago(20), n, :second))

    assert [{id, {:ok, _}}] = Builds.expire_due(@now)
    assert id == oldest.id
    assert Enum.all?(newer ++ mains, &kept?/1)
  end

  test "counts a person's builds, which no token named a ref of, as theirs", c do
    other = person_fixture()
    mine = for n <- 1..51, do: build!(c, nil, DateTime.add(ago(5), n, :second))
    theirs = build!(c, nil, ago(6), by: other.id)

    assert [{id, {:ok, _}}] = Builds.expire_due(@now)
    assert id == hd(mine).id
    assert kept?(theirs)
  end

  test "removes the graph documents nothing else keeps, with their names", c do
    old = build!(c, "refs/heads/main", ago(40))
    keeper = build!(c, "refs/heads/main", ago(1))
    alone = document!(c, "sha256:alone")
    shared = document!(c, "sha256:shared")
    link!(old, alone)
    link!(old, shared)
    link!(keeper, shared)

    assert [{_id, {:ok, 1}}] = Builds.expire_due(@now)
    refute Repo.get(GraphDocument, alone.id)
    assert Repo.get(GraphDocument, shared.id)

    refute Repo.exists?(
             from n in "graph_document_names",
               where: n.graph_document_id == type(^alone.id, :binary_id)
           )
  end

  @tag evidence: "D-214"
  test "removes the assistant document nothing else names, as the runtime role", c do
    alone = assistant!(c, "sha256:alone")
    shared = assistant!(c, "sha256:shared")
    old = build!(c, "refs/heads/main", ago(40), assistant: alone)
    older = build!(c, "refs/heads/main", ago(41), assistant: shared)
    _keeper = build!(c, "refs/heads/main", ago(1), assistant: shared)

    Repo.query!("SET LOCAL ROLE ehos_app")

    assert [{_older, {:ok, 0}}, {_old, {:ok, 0}}] = Builds.expire_due(@now)
    refute kept?(old) or kept?(older)
    refute Repo.get(AssistantDocument, alone.id)
    assert Repo.get(AssistantDocument, shared.id)
  end

  # A deployment or a registration takes the application's assistant documents' lock before its
  # graph documents' (D-123's, through `Landscape.keep`); an expiry that took them the other way
  # round would deadlock with one of them.
  @tag evidence: "D-214"
  test "takes the assistant documents' lock before it deletes the build and takes the graph documents'",
       c do
    old = build!(c, "refs/heads/main", ago(40), assistant: assistant!(c, "sha256:alone"))
    link!(old, document!(c, "sha256:graph"))
    handler = {__MODULE__, make_ref()}
    test = self()

    :ok =
      :telemetry.attach(
        handler,
        [:ehos, :repo, :query],
        fn _event, _measurements, metadata, _config ->
          cond do
            self() != test ->
              :ok

            metadata.query =~ "advisory_xact_lock(" ->
              send(test, {handler, metadata.params})

            metadata.query =~ ~r/^DELETE FROM "application_builds"/ ->
              send(test, {handler, :build})

            true ->
              :ok
          end
        end,
        nil
      )

    try do
      assert {:ok, 1} = Builds.expire(old.id, @now)
    after
      :telemetry.detach(handler)
    end

    # And the assistant documents' before the build's row is deleted, which a registration of the
    # same build would wait on while it holds them shared.
    assert locks(handler) == [
             ["build:" <> old.id],
             ["assistant_documents:" <> c.application_id],
             :build,
             ["assistant_documents:" <> c.application_id],
             ["graph_documents:" <> c.application_id]
           ]
  end

  @tag evidence: "D-EI"
  test "removes the export document nothing else names, as the runtime role", c do
    alone = export!(c, "sha256:alone")
    shared = export!(c, "sha256:shared")
    old = build!(c, "refs/heads/main", ago(40), export: alone)
    older = build!(c, "refs/heads/main", ago(41), export: shared)
    _keeper = build!(c, "refs/heads/main", ago(1), export: shared)

    Repo.query!("SET LOCAL ROLE ehos_app")

    assert [{_older, {:ok, 0}}, {_old, {:ok, 0}}] = Builds.expire_due(@now)
    refute kept?(old) or kept?(older)
    refute Repo.get(ExportDocument, alone.id)
    assert Repo.get(ExportDocument, shared.id)
  end

  @tag evidence: "D-EI"
  test "asks whether anything still names an export document by an index on each table" do
    for table <- ["deployments", "application_builds"] do
      %{rows: indexes} =
        Repo.query!(
          "SELECT indexdef FROM pg_indexes " <>
            "WHERE schemaname = current_schema() AND tablename = $1",
          [table]
        )

      assert Enum.any?(
               indexes,
               fn [index] ->
                 index =~ "(ei_export_document_id)" and
                   index =~ "WHERE (ei_export_document_id IS NOT NULL)"
               end
             ),
             table
    end
  end

  test "keeps the export document a deployment names", c do
    document = export!(c, "sha256:deployed")
    old = build!(c, "refs/heads/main", ago(40), export: document)
    deployment = named!(c, build!(c, "refs/heads/main", ago(1)))
    Repo.update!(Ecto.Changeset.change(deployment, ei_export_document_id: document.id))

    assert {:ok, 0} = Builds.expire(old.id, @now)
    refute kept?(old)
    assert Repo.get(ExportDocument, document.id)
  end

  # A deployment or a registration takes the application's assistant documents' lock before its
  # export documents', and those before its graph documents'.
  @tag evidence: "D-EI"
  test "takes the export documents' lock after the assistant documents' and before the build is deleted",
       c do
    old =
      build!(c, "refs/heads/main", ago(40),
        assistant: assistant!(c, "sha256:alone"),
        export: export!(c, "sha256:alone")
      )

    link!(old, document!(c, "sha256:graph"))
    handler = {__MODULE__, make_ref()}
    test = self()

    :ok =
      :telemetry.attach(
        handler,
        [:ehos, :repo, :query],
        fn _event, _measurements, metadata, _config ->
          cond do
            self() != test ->
              :ok

            metadata.query =~ "advisory_xact_lock(" ->
              send(test, {handler, metadata.params})

            metadata.query =~ ~r/^DELETE FROM "application_builds"/ ->
              send(test, {handler, :build})

            true ->
              :ok
          end
        end,
        nil
      )

    try do
      assert {:ok, 1} = Builds.expire(old.id, @now)
    after
      :telemetry.detach(handler)
    end

    assert locks(handler) == [
             ["build:" <> old.id],
             ["assistant_documents:" <> c.application_id],
             ["ei_export_documents:" <> c.application_id],
             :build,
             ["assistant_documents:" <> c.application_id],
             ["ei_export_documents:" <> c.application_id],
             ["graph_documents:" <> c.application_id]
           ]
  end

  defp locks(handler) do
    receive do
      {^handler, params} -> [params | locks(handler)]
    after
      0 -> []
    end
  end

  # D-146 (#1037): a build a deployment names is kept for good, whatever became of the deployment.
  test "keeps a build a deployment names, however old", c do
    named = build!(c, "refs/heads/main", ago(90))
    named!(c, named)

    assert Builds.expire_due(@now) == []
    assert Builds.expire(named.id, @now) == {:error, :not_due}
    assert kept?(named)
  end

  test "counts no build a deployment names among its ref's unused ones", c do
    named = build!(c, "refs/pull/7/merge", ago(10))
    named!(c, named)
    unused = for n <- 1..50, do: build!(c, "refs/pull/7/merge", DateTime.add(ago(9), n, :second))

    assert Builds.expire_due(@now) == []
    assert Builds.expire(hd(unused).id, @now) == {:error, :not_due}

    # A 51st unused one: the oldest unused goes, and the named one stays.
    _newest = build!(c, "refs/pull/7/merge", ago(1))
    assert [{id, {:ok, _}}] = Builds.expire_due(@now)
    assert id == hd(unused).id
    assert kept?(named)
  end

  test "is asked again under the build's lock, and a build not due stays", c do
    young = build!(c, "refs/heads/main", ago(1))
    assert Builds.expire(young.id, @now) == {:error, :not_due}
    assert kept?(young)
    assert Builds.expire(Ecto.UUID.generate(), @now) == {:error, :not_found}
  end

  # The tests run as the tables' owner; the governance plane runs as the runtime role, which may
  # lock no row of a build or a document, and delete no document's names but by their cascade.
  test "removes a build and its documents as the runtime role", c do
    old = build!(c, "refs/heads/main", ago(40))
    alone = document!(c, "sha256:runtime")
    link!(old, alone)

    Repo.query!("SET LOCAL ROLE ehos_app")

    assert [{_id, {:ok, 1}}] = Builds.expire_due(@now)
    refute Repo.get(GraphDocument, alone.id)
  end

  test "keeps a build's documents as the runtime role, under the lock the expiry takes", c do
    young = build!(c, "refs/heads/main", ago(1))
    {:ok, set} = Ehos.Landscape.read(c.name, [domain_graph(c.name, [], [])])

    Repo.query!("SET LOCAL ROLE ehos_app")
    assert Ehos.Landscape.keep_for_build(young.id, c.application_id, set) == :ok
  end

  test "shares a pass's pages across nodes: a build another node is removing is left to it", c do
    old = build!(c, "refs/heads/main", ago(40))

    assert [{id, {:error, :taken}}] =
             Builds.expire_due(@now, expire: fn _id, _now -> {:error, :taken} end)

    assert id == old.id
    assert kept?(old)
  end

  test "a pass removes what is due", c do
    old = build!(c, "refs/heads/main", DateTime.add(DateTime.utc_now(), -31, :day))
    assert [{id, {:ok, _}}] = Expirer.pass()
    assert id == old.id
  end

  @tag evidence: "#1593"
  test "a pass removes nothing while an upgrade rolls out past this release", c do
    old = build!(c, "refs/heads/main", DateTime.add(DateTime.utc_now(), -31, :day))
    apply_unknown_migration()

    assert Expirer.pass() == []
    assert kept?(old)
  end
end
