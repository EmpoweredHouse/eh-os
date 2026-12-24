defmodule EhosWeb.EhosYamlControllerTest do
  use EhosWeb.ConnCase, async: true

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Applications.Manifest
  alias Ehos.Audit.Event
  alias Ehos.Repo

  @moduletag evidence: "D-51"

  @path "/api/v1/ehos-yaml/check"
  @valid "schema: ehos.yaml/v1\nserves:\n  - name: web\n    port: 4000\nhealth:\n  port: 4001\n  ready: /r\n  live: /l\n"

  # Anyone with a credential for EHOS's API may check: this person holds no role at all. Issuing
  # it is recorded, so it is issued before anything is counted.
  setup do
    {:ok, %{token: token}} = ehos_credential(person_fixture())
    %{token: token}
  end

  defp check(conn, token, document, content_type \\ "application/yaml") do
    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("content-type", content_type)
    # D-250: a body past 64 KiB says its length, as a client's does.
    |> put_req_header("content-length", Integer.to_string(byte_size(document)))
    |> post(@path, document)
  end

  defp rows, do: Repo.aggregate(Event, :count)

  test "a valid file: what EHOS reads, defaults applied, and what the generator adds", %{
    conn: conn,
    token: token
  } do
    before = rows()

    assert %{
             "valid" => true,
             "version" => "ehos.yaml/v1",
             "latest" => "ehos.yaml/v9",
             "document" => %{
               "application" => nil,
               "needs" => %{"database" => nil},
               "serves" => [%{"name" => "web", "port" => 4000, "public" => false}],
               "health" => %{"port" => 4001, "ready" => "/r", "live" => "/l"}
             },
             "manifest_adds" => [%{"key" => "schema", "source" => "ehos.manifest/v2" <> _} | _]
           } = conn |> check(token, @valid) |> json_response(200)

    assert rows() == before
  end

  # D-175: JSON may escape the slash of the schema's value; the document is still a manifest.
  @tag evidence: "D-175"
  test "a manifest whose schema escapes a character is checked as a manifest",
       %{conn: conn, token: token} do
    manifest =
      ~S({"schema":"ehos.manifest\/v9","ehos_yaml":"ehos.yaml/v8","kind":"service",) <>
        ~S("application":"invoice-pdf","health":{"port":8081,"ready":"/r","live":"/l"}})

    assert %{"valid" => true, "version" => "ehos.manifest/v9", "kind" => "service"} =
             conn |> check(token, manifest) |> json_response(200)
  end

  @tag evidence: "D-175"
  test "a v8 file: the kind, the utility services asked for, and the keys its manifest adds",
       %{conn: conn, token: token} do
    file = """
    schema: ehos.yaml/v8
    needs:
      services:
        - name: invoice-pdf
    health:
      port: 4001
      ready: /r
      live: /l
    """

    assert %{
             "valid" => true,
             "version" => "ehos.yaml/v8",
             "document" => %{
               "kind" => "application",
               "needs" => %{"services" => [%{"name" => "invoice-pdf"}]}
             },
             "manifest_adds" => [
               %{"key" => "schema", "source" => "ehos.manifest/v9, in place of ehos.yaml/v8"} | _
             ]
           } = conn |> check(token, file) |> json_response(200)

    service = """
    schema: ehos.yaml/v8
    kind: service
    application: invoice-pdf
    health:
      port: 4001
      ready: /r
      live: /l
    """

    assert %{
             "document" => %{"kind" => "service", "application" => "invoice-pdf"},
             "manifest_adds" => [
               %{"key" => "schema", "source" => "ehos.manifest/v9, in place of ehos.yaml/v8"},
               %{"key" => "ehos_yaml", "source" => "ehos.yaml/v8"}
             ]
           } = conn |> check(token, service) |> json_response(200)

    assert %{
             "valid" => false,
             "errors" => [
               %{
                 "path" => "needs.people",
                 "line" => 9,
                 "message" =>
                   "is not for a utility service, which does not read the people directory: " <>
                     "remove it"
               }
             ]
           } =
             conn
             |> check(token, service <> "needs:\n  people: read\n")
             |> json_response(422)
  end

  test "a refused file: 422, each reason with its path and line, and nothing recorded", %{
    conn: conn,
    token: token
  } do
    before = rows()

    assert %{
             "valid" => false,
             "errors" => [
               %{"path" => "host", "line" => 2, "message" => "is not a field of ehos.yaml/v1"}
             ]
           } =
             conn
             |> check(token, String.replace(@valid, "serves:", "host: db.example.com\nserves:"))
             |> json_response(422)

    assert rows() == before
  end

  test "a manifest, sent as JSON, shows what EHOS would act on", %{conn: conn, token: token} do
    body = Jason.encode!(manifest_fixture())

    assert %{
             "valid" => true,
             "version" => "ehos.manifest/v1",
             "application" => "office",
             "digest" => "sha256:" <> _,
             "authority_digest" => "sha256:" <> _,
             "roles" => [%{"name" => "office.accountant", "capabilities" => [_ | _]}],
             "runtime" => nil
           } = conn |> check(token, body, "application/json") |> json_response(200)
  end

  @tag evidence: "D-52"
  test "a v2 manifest gives its two digests, and what EHOS reads from its ehos.yaml keys", %{
    conn: conn,
    token: token
  } do
    body = File.read!("test/support/fixtures/manifests/ledger.v2.json")
    {:ok, parsed} = Manifest.parse(body)

    assert %{
             "valid" => true,
             "version" => "ehos.manifest/v2",
             "application" => "ledger",
             "digest" => digest,
             "authority_digest" => authority_digest,
             "roles" => [%{"name" => "ledger.auditor"}, %{"name" => "ledger.clerk"}],
             "runtime" => %{
               "ehos_yaml" => "ehos.yaml/v1",
               "needs" => %{"database" => %{"engine" => "postgres", "version" => ">= 16"}},
               "serves" => [%{"name" => "web", "port" => 4000, "public" => true}],
               "health" => %{"port" => 4001}
             }
           } = conn |> check(token, body, "application/json") |> json_response(200)

    assert digest == parsed.digest
    assert authority_digest == parsed.authority_digest
  end

  # D-69: a v2 manifest of ehos.yaml/v2 says whether its pages sign people in.
  test "a v2 manifest's runtime has sign_in, read from ehos.yaml/v2", %{conn: conn, token: token} do
    body =
      "test/support/fixtures/manifests/ledger.v2.json"
      |> File.read!()
      |> Jason.decode!()
      |> Map.merge(%{"ehos_yaml" => "ehos.yaml/v2", "sign_in" => %{"applications" => ["pages"]}})
      |> Jason.encode!()

    assert %{"runtime" => runtime} =
             conn |> check(token, body, "application/json") |> json_response(200)

    # Exactly the ehos.yaml keys of its version, and the version: nothing else the model has.
    assert runtime |> Map.keys() |> Enum.sort() == ~w(ehos_yaml health needs serves sign_in)
    assert runtime["sign_in"] == %{"applications" => ["pages"]}
  end

  test "a v2 manifest of ehos.yaml/v1 has no sign_in in its runtime", %{conn: conn, token: token} do
    body = File.read!("test/support/fixtures/manifests/ledger.v2.json")

    assert %{"runtime" => runtime} =
             conn |> check(token, body, "application/json") |> json_response(200)

    assert runtime |> Map.keys() |> Enum.sort() == ~w(ehos_yaml health needs serves)
  end

  test "a refused manifest gives the manifest's own reasons", %{conn: conn, token: token} do
    body = manifest_fixture() |> Map.delete("roles") |> Jason.encode!()

    assert %{
             "errors" => [
               %{
                 "path" => "",
                 "line" => nil,
                 "message" => "roles: must declare at least one role"
               }
             ]
           } =
             conn |> check(token, body, "application/json") |> json_response(422)
  end

  test "a manifest with a syntax error is refused for it, however large", %{
    conn: conn,
    token: token
  } do
    body =
      ~s({"schema": "ehos.manifest/v1", "application": "x",}) <> String.duplicate(" ", 70_000)

    assert %{"errors" => [%{"message" => "the manifest is not JSON" <> _}]} =
             conn |> check(token, body, "application/json") |> json_response(422)
  end

  test "without a credential it is refused, and nothing is read", %{conn: conn} do
    assert %{"error" => "missing", "message" => _} =
             conn
             |> put_req_header("content-type", "application/yaml")
             |> post(@path, @valid)
             |> json_response(401)
  end
end
