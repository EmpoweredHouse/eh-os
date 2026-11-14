defmodule EhosWeb.BuildOpenapiTest do
  # D-175 (#1599): a utility service's build may carry one OpenAPI file, kept as it came and given
  # as a download to whoever may read the service's builds; an application's build carries none.
  use EhosWeb.ConnCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ClusterMocks
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Builds.Build

  @moduletag evidence: "D-175"
  @moduletag :capture_log

  @v2 "test/support/fixtures/manifests/ledger.v2.json"
  @image "ghcr.io/acme/invoice-pdf@sha256:" <> String.duplicate("a", 64)
  @boundary "ehos-build-boundary"
  @openapi "openapi: 3.1.0\ninfo: {title: invoice-pdf, version: '1'}\npaths: {}\n"

  setup :verify_on_exit!

  setup do
    mock_apply_application_ok()

    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    admin = Scope.for_person(administrator)
    name = "invoice-pdf-#{System.unique_integer([:positive])}"
    manifest = Jason.encode!(service(name))
    {:ok, _version, :created} = Applications.submit_manifest(admin, manifest)

    %{administrator: administrator, admin: admin, name: name, manifest: manifest}
  end

  defp service(name) do
    %{
      "schema" => "ehos.manifest/v9",
      "ehos_yaml" => "ehos.yaml/v8",
      "kind" => "service",
      "application" => name,
      "serves" => [%{"name" => "http", "port" => 8080}],
      "health" => %{"port" => 8081, "ready" => "/ready", "live" => "/live"}
    }
  end

  defp credential(person) do
    {:ok, %{token: token}} = ehos_credential(person)
    token
  end

  defp sha256(bytes), do: :sha256 |> :crypto.hash(bytes) |> Base.encode16(case: :lower)

  defp file(path, bytes),
    do: %{"path" => path, "bytes" => byte_size(bytes), "sha256" => sha256(bytes)}

  # The parts of a registration, the OpenAPI file last; `named` is what the index names.
  defp parts(manifest, opts) do
    sent = Keyword.get(opts, :sent, @openapi)
    named = Keyword.get(opts, :named, {"openapi.yaml", @openapi})

    index =
      %{
        "schema" => "ehos.bundle/v2",
        "manifest" => file("ehos.manifest.json", manifest),
        "graph" => []
      }
      |> then(fn index ->
        case named do
          nil -> index
          {path, bytes} -> Map.put(index, "openapi", file(path, bytes))
        end
      end)

    [
      {"build", Jason.encode!(%{"image" => @image})},
      {"bundle", Jason.encode!(index)},
      {"manifest", manifest}
    ] ++ if(sent, do: [{"openapi", sent}], else: [])
  end

  defp register(person, name, parts) do
    body =
      Enum.map_join(parts, fn {part, bytes} ->
        "--#{@boundary}\r\ncontent-disposition: form-data; name=\"#{part}\"\r\n\r\n#{bytes}\r\n"
      end) <> "--#{@boundary}--\r\n"

    build_conn()
    |> put_req_header("authorization", "Bearer #{credential(person)}")
    |> put_req_header("content-type", "multipart/form-data; boundary=#{@boundary}")
    |> post("/api/v1/applications/#{name}/builds", body)
  end

  # As a client that names no type asks: refusals are JSON, as on every route of the API.
  defp download(person, name, id) do
    build_conn()
    |> put_req_header("authorization", "Bearer #{credential(person)}")
    |> put_req_header("accept", "*/*")
    |> get("/api/v1/applications/#{name}/builds/#{id}/openapi")
  end

  test "a utility service's build keeps its OpenAPI file, given back as it came", c do
    assert %{"build" => %{"id" => id, "openapi" => "openapi.yaml"}} =
             c.administrator |> register(c.name, parts(c.manifest, [])) |> json_response(201)

    conn = download(c.administrator, c.name, id)

    assert conn.status == 200
    assert conn.resp_body == @openapi
    assert get_resp_header(conn, "content-type") == ["application/octet-stream"]
    assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]

    assert get_resp_header(conn, "content-disposition") ==
             [~s(attachment; filename="#{c.name}-openapi.yaml")]

    assert {:ok, [%Build{openapi: nil}]} = Ehos.Builds.list(c.admin, c.name)
  end

  test "a build without one has none to download", c do
    assert %{"build" => %{"id" => id, "openapi" => nil}} =
             c.administrator
             |> register(c.name, parts(c.manifest, sent: nil, named: nil))
             |> json_response(201)

    assert json_response(download(c.administrator, c.name, id), 404)["error"] == "not_found"
    assert json_response(download(c.administrator, c.name, "not-an-id"), 404)
  end

  test "a person who may not read the service's builds downloads nothing", c do
    %{"build" => %{"id" => id}} =
      c.administrator |> register(c.name, parts(c.manifest, [])) |> json_response(201)

    assert json_response(download(person_fixture(), c.name, id), 403)["error"] == "forbidden"
  end

  test "an OpenAPI file that is not the one the index names, or that it does not name, is refused",
       c do
    assert %{"reasons" => ["openapi: is not the one bundle.json names, by its size and SHA-256"]} =
             c.administrator
             |> register(c.name, parts(c.manifest, sent: @openapi <> "#"))
             |> json_response(422)

    assert %{"reasons" => ["openapi: bundle.json names openapi.yaml, and none was sent"]} =
             c.administrator
             |> register(c.name, parts(c.manifest, sent: nil))
             |> json_response(422)

    assert %{"reasons" => ["openapi: was sent, and bundle.json names no OpenAPI file"]} =
             c.administrator
             |> register(c.name, parts(c.manifest, named: nil))
             |> json_response(422)
  end

  test "an OpenAPI file past 1 MiB is refused before it is kept", c do
    large = String.duplicate("a", 1_048_577)

    conn =
      register(
        c.administrator,
        c.name,
        parts(c.manifest, sent: large, named: {"openapi.json", large})
      )

    assert json_response(conn, 413)["error"] == "too_large"
  end

  test "an application's build carries no OpenAPI file", c do
    name = "office-client-#{System.unique_integer([:positive])}"

    manifest =
      @v2 |> File.read!() |> Jason.decode!() |> rename_manifest_v2(name) |> Jason.encode!()

    {:ok, _version, :created} = Applications.submit_manifest(c.admin, manifest)

    assert %{
             "reasons" => [
               "openapi: an application's build carries no OpenAPI file; its description " <>
                 "comes from its contract"
             ]
           } =
             c.administrator |> register(name, parts(manifest, [])) |> json_response(422)
  end

  test "a part after the OpenAPI file is refused", c do
    parts = parts(c.manifest, []) ++ [{"graph", "{}"}]

    assert json_response(register(c.administrator, c.name, parts), 422)["message"] =~
             "ends with its part openapi"
  end

  # Both or neither: a file with no name, or a name with no file, is refused by the database too.
  test "the database keeps an OpenAPI file and its name together", c do
    application = Applications.get_application_by_name(c.name)

    for {bytes, path} <- [{nil, "openapi.yaml"}, {@openapi, nil}] do
      build = %Build{
        application_id: application.id,
        image: @image,
        image_digest: "sha256:" <> String.duplicate("a", 64),
        manifest: c.manifest,
        manifest_digest: "sha256:" <> String.duplicate("d", 64),
        bundle_digest: String.duplicate("e", 64),
        openapi: bytes,
        openapi_path: path,
        registered_by_id: c.administrator.id,
        registered_at: DateTime.utc_now()
      }

      assert_raise Ecto.ConstraintError, ~r/application_builds_openapi/, fn ->
        Ehos.Repo.insert!(build)
      end
    end
  end
end
