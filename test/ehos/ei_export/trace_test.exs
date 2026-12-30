defmodule Ehos.EiExport.TraceTest do
  # D-266: the database reports an export document that no decision of EHOS explains, and none that
  # a build brings or takes with it. It looks for the decision as each transaction commits, so these
  # tests commit: see Ehos.Unboxed. The sandbox is one transaction, where any decision explains any
  # change.
  use Ehos.DataCase, async: false

  import Ecto.Query, only: [from: 2]
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.EiExportFixtures

  import Ehos.Unboxed,
    only: [
      committed_person: 2,
      forget_changes: 0,
      remove_application: 1,
      remove_on_exit: 1,
      run: 1
    ]

  alias Ehos.Accounts.Scope
  alias Ehos.Applications.Application
  alias Ehos.Audit.Event
  alias Ehos.Builds
  alias Ehos.EiExport.{Document, ExportDocument}

  @moduletag evidence: "D-EI"

  setup {Ehos.Unboxed, :global_bindings_lock}

  setup do
    # Unique beyond this run: the cleanup deletes by this name.
    name = "trace#{binary_part(Ecto.UUID.generate(), 0, 8)}"
    people = remove_on_exit(fn _people -> remove_application(name) end)

    manifest =
      "test/support/fixtures/manifests/ledger.v2.json"
      |> File.read!()
      |> Jason.decode!()
      |> rename_manifest_v2(name)

    {administrator, version} =
      run(fn ->
        administrator = committed_person(people, person_fixture())
        bind_role(administrator, "ehos.administrator")
        {administrator, submit_manifest!(administrator, manifest)}
      end)

    # The fixtures above are changes with no decision beside them.
    :ok = forget_changes()

    %{
      admin: Scope.for_person(administrator),
      application: run(fn -> Repo.get!(Application, version.application_id) end),
      manifest: Jason.encode!(manifest),
      export: export_bytes(export_document(%{"application" => name}))
    }
  end

  test "a document that a build brings, and takes with it as it ends, is not reported", c do
    build =
      run(fn ->
        {:ok, build, :created} = Builds.register(c.admin, c.application, parts(c))
        build
      end)

    assert traced() == ["insert"]
    later = DateTime.add(build.registered_at, 400, :day)
    assert {:ok, 0} = run(fn -> Builds.expire(build.id, later) end)

    assert traced() == ["insert", "delete"]
    assert reports() == []
  end

  test "a document added by hand is reported, by its application and digest", c do
    {:ok, %{document: document, digest: digest}} = Document.read(c.export, c.application.name)

    id =
      run(fn ->
        {:ok, id} =
          Repo.transact(fn ->
            Repo.query!("SET LOCAL ROLE ehos_app")

            row = %ExportDocument{
              application_id: c.application.id,
              digest: digest,
              document: %{document | "views" => []},
              exported_views: 0
            }

            {:ok, Repo.insert!(row).id}
          end)

        id
      end)

    assert [report] = reports()

    assert Map.take(report, ["table", "operation", "row", "values"]) == %{
             "table" => "ei_export_documents",
             "operation" => "insert",
             "row" => id,
             "values" => %{"application_id" => c.application.id, "digest" => digest}
           }
  end

  # The parts of a build with the application's export document.
  defp parts(c) do
    index = %{
      "schema" => "ehos.bundle/v4",
      "manifest" => file("ehos.manifest.json", c.manifest),
      "graph" => [],
      "ei_export" => file("ei_export.json", c.export)
    }

    %{
      build:
        Jason.encode!(%{"image" => "ghcr.io/acme/ledger@sha256:" <> String.duplicate("a", 64)}),
      bundle: Jason.encode!(index),
      manifest: c.manifest,
      graph: [],
      ei_export: c.export
    }
  end

  defp file(path, bytes) do
    %{
      "path" => path,
      "bytes" => byte_size(bytes),
      "sha256" => :sha256 |> :crypto.hash(bytes) |> Base.encode16(case: :lower)
    }
  end

  defp traced do
    run(fn ->
      List.flatten(
        Repo.query!(
          "SELECT operation FROM state_changes WHERE table_name = 'ei_export_documents' ORDER BY id"
        ).rows
      )
    end)
  end

  defp reports do
    run(fn ->
      Repo.all(
        from e in Event,
          where: e.action == "rights.change_outside",
          order_by: fragment("(details->>'change')::bigint"),
          select: e.details
      )
    end)
  end
end
