defmodule EhosWeb.UtilityServiceLiveTest do
  use EhosWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.ClusterMocks

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Applications.EhosYaml

  # An environment's page reads its state from the cluster when it opens.
  setup do: mock_environment_status_not_found()

  @moduletag evidence: "D-175"

  setup %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    name = "invoice-pdf-#{System.unique_integer([:positive])}"

    %{
      conn: log_in_person(conn, administrator),
      scope: Scope.for_person(administrator),
      name: name
    }
  end

  defp ehos_yaml(name) do
    """
    schema: ehos.yaml/v8
    kind: service
    application: #{name}
    serves:
      - name: http
        port: 8080
    health:
      port: 8081
      ready: /ready
      live: /live
    """
  end

  defp upload(view, name, document) do
    view
    |> file_input("#manifest-upload", :manifest, [
      %{name: name, content: document, type: "application/octet-stream"}
    ])
    |> render_upload(name)

    view |> form("#manifest-upload") |> render_submit()
  end

  test "the upload registers a utility service from its ehos.yaml, and lists its kind", %{
    conn: conn,
    name: name
  } do
    {:ok, view, _html} = live(conn, ~p"/applications?new")
    upload(view, "ehos.yaml", ehos_yaml(name))

    assert assert_redirect(view, "/applications/#{name}/access")["info"] =~
             "EHOS recorded the version sha256:"

    assert %{kind: :service} = Applications.get_application_by_name(name)

    {:ok, list, _html} = live(conn, ~p"/applications")
    assert has_element?(list, "#applications tr", "Utility service")
  end

  test "the upload refuses an application's ehos.yaml, and registers nothing", %{
    conn: conn,
    name: name
  } do
    {:ok, view, _html} = live(conn, ~p"/applications?new")
    file = String.replace(ehos_yaml(name), "kind: service\n", "")
    upload(view, "ehos.yaml", file)

    assert has_element?(view, "#manifest-refusals li", "the file is an application's")
    assert Applications.get_application_by_name(name) == nil
  end

  # JSON may escape the slash of the schema's value; the upload still reads the file as a manifest.
  test "the upload takes a manifest whose schema escapes a character", %{conn: conn, name: name} do
    {:ok, manifest} = EhosYaml.service_manifest(ehos_yaml(name))
    escaped = String.replace(manifest, "ehos.manifest/v9", "ehos.manifest\\/v9")
    assert escaped =~ ~S("ehos.manifest\/v9")

    {:ok, view, _html} = live(conn, ~p"/applications?new")
    upload(view, "manifest.json", escaped)

    assert assert_redirect(view, "/applications/#{name}/access")["info"] =~
             "EHOS recorded the version sha256:"
  end

  test "an application's pages open for a utility service, which has no roles", %{
    conn: conn,
    scope: scope,
    name: name
  } do
    {:ok, manifest} = EhosYaml.service_manifest(ehos_yaml(name))
    {:ok, version, :created} = Applications.submit_manifest(scope, manifest)
    environment = environment_fixture()
    put_in_force(scope, version, environment)

    for path <- [
          ~p"/applications/#{name}",
          ~p"/applications/#{name}/promotions",
          ~p"/applications/#{name}/access",
          ~p"/applications/#{name}/previews",
          ~p"/applications/#{name}/environments/#{environment.name}",
          ~p"/applications/#{name}/promotions",
          ~p"/applications/#{name}/settings",
          ~p"/bindings",
          ~p"/account/roles",
          ~p"/landscape?environment=#{environment.name}",
          ~p"/applications/#{name}/promotions/deploy?environment=#{environment.name}"
        ] do
      assert {:ok, _view, _html} = live(conn, path), path
    end

    {:ok, view, _html} = live(conn, ~p"/applications/#{name}/access")
    assert view |> element("#application-kind") |> render() =~ "Utility service"
    assert has_element?(view, "#object-tab-access[aria-current='page']")
    assert has_element?(view, "#roles-explained", "no person gets a role of it")
    assert has_element?(view, "#application-kind", "the versions of the utility service")
    assert has_element?(view, "#roles-in-force", "Versions in force in each environment")
    assert has_element?(view, "#versions-#{version.id}", "0 roles")
  end

  # #1599: a build's OpenAPI file is offered as a download, never rendered.
  test "the builds tab offers a build's OpenAPI file, which the console gives as it came", %{
    conn: conn,
    scope: scope,
    name: name
  } do
    {:ok, version, :created} = Applications.submit_file(scope, ehos_yaml(name))
    openapi = "openapi: 3.1.0\ninfo: {title: x, version: '1'}\npaths: {}\n"

    build =
      Ehos.Repo.insert!(%Ehos.Builds.Build{
        application_id: version.application_id,
        image: "ghcr.io/acme/invoice-pdf@sha256:" <> String.duplicate("a", 64),
        image_digest: "sha256:" <> String.duplicate("a", 64),
        manifest: "{}",
        manifest_digest: "sha256:" <> String.duplicate("d", 64),
        bundle_digest: String.duplicate("e", 64),
        openapi: openapi,
        openapi_path: "openapi.yaml",
        registered_by_id: scope.person.id,
        registered_at: DateTime.utc_now()
      })

    {:ok, view, _html} = live(conn, ~p"/applications/#{name}/promotions")

    assert has_element?(
             view,
             ~s(#build-openapi-#{build.id}[href="/applications/#{name}/builds/#{build.id}/openapi"])
           )

    downloaded = get(conn, ~p"/applications/#{name}/builds/#{build.id}/openapi")
    assert downloaded.resp_body == openapi
    assert get_resp_header(downloaded, "content-type") == ["application/octet-stream"]
  end
end
