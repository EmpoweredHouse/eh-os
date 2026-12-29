defmodule EhosWeb.ApplicationsLiveTest do
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.RateLimits, only: [stub_hits: 1]

  alias Ehos.Applications
  alias Ehos.Deployments.Deployment
  alias EhosWeb.ApplicationLive.Format

  @moduletag evidence: "D-32"

  setup %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    %{conn: log_in_person(conn, administrator), administrator: administrator}
  end

  defp upload(view, document) do
    view
    |> file_input("#manifest-upload", :manifest, [
      %{name: "manifest.json", content: document, type: "application/json"}
    ])
    |> render_upload("manifest.json")

    view |> form("#manifest-upload") |> render_submit()
  end

  test "an uploaded manifest creates the application, and the page moves to it", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/applications?new")

    upload(view, Jason.encode!(manifest_fixture()))

    assert assert_redirect(view, "/applications/office/access")["info"] =~
             "EHOS recorded the version sha256:"

    assert Applications.get_application_by_name("office")
  end

  test "a person over the limit is told when to try again, and nothing is registered", %{
    conn: conn,
    administrator: administrator
  } do
    {:ok, view, _html} = live(conn, ~p"/applications?new")
    stub_hits(%{"document_checks:#{administrator.id}" => {:deny, 29_000}})

    upload(view, Jason.encode!(manifest_fixture()))

    assert view |> element("#manifest-refusals") |> render() =~
             "EHOS did not read the file. You sent too many files. Choose the file again in 30 seconds."

    refute Applications.get_application_by_name("office")
  end

  test "the same manifest uploaded again changes nothing, and says so", %{
    conn: conn,
    administrator: administrator
  } do
    submit_manifest!(administrator)
    {:ok, view, _html} = live(conn, ~p"/applications")

    assert has_element?(view, ~s(#applications a[data-row-link][href="/applications/office"]))
    assert has_element?(view, "#applications td", "office")

    # #1212: the upload registers a new application; a build is deployed from the Builds tab.
    assert has_element?(view, "#new-manifest", "Register an application")

    # D-223: the head of the card opens the upload under it, and the list stays.
    view |> element("#new-manifest") |> render_click()
    assert has_element?(view, "#applications #manifest-upload")

    assert has_element?(
             view,
             "#manifest-help",
             "use the Promotions tab on the page of the application"
           )

    assert has_element?(view, "#applications td", "office")
    assert page_title(view) =~ "Register an application"
    upload(view, Jason.encode!(manifest_fixture()))

    assert assert_redirect(view, "/applications/office/access")["info"] =~
             "EHOS changed nothing"
  end

  test "a refused manifest lists every reason and creates nothing", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/applications?new")
    document = manifest_fixture() |> Map.put("application", "ehos") |> Map.put("approved", true)

    upload(view, Jason.encode!(document))

    assert has_element?(
             view,
             "#manifest-refusals li",
             "application: is the platform's own namespace"
           )

    assert has_element?(view, "#manifest-refusals li", ~s("approved" is not a field))
    assert Applications.get_application_by_name("ehos") == nil
  end

  # D-49: a refusal's reasons quote the manifest, and its row is jsonb, which cannot hold a NUL.
  @tag evidence: "FM-21"
  test "an uploaded manifest holding a NUL is refused, and recorded, quoting nothing",
       %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/applications?new")

    document =
      manifest_fixture() |> put_in(["roles", Access.at(0), "capabilities"], ["x\u0000"])

    upload(view, Jason.encode!(document))

    reason = "the manifest holds a NUL character (\\u0000), which EHOS cannot store"
    assert view |> element("#manifest-refusals") |> render() =~ reason
    refute has_element?(view, "#manifest-refusals li:nth-child(2)")

    assert %Ehos.Audit.Event{outcome: :refused, reason: "invalid", details: details} =
             Ehos.Repo.get_by!(Ehos.Audit.Event, action: "manifest.submit")

    assert details == %{"refusals" => [reason]}
  end

  # D-175: the upload takes a manifest or an ehos.yaml, of any name and type, and reads what it
  # holds; only its size refuses it before it is read.
  test "a file that is too large is refused before it is read", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/applications?new")

    view
    |> file_input("#manifest-upload", :manifest, [
      %{
        name: "manifest.json",
        content: String.duplicate(" ", Applications.max_manifest_bytes() + 1),
        type: "application/json"
      }
    ])
    |> render_upload("manifest.json")

    assert render(view) =~ "The file is larger than 1 MiB."
  end

  test "a file chosen and left is chosen no more when the form opens again", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/applications?new")

    view
    |> file_input("#manifest-upload", :manifest, [
      %{
        name: "manifest.json",
        content: String.duplicate(" ", Applications.max_manifest_bytes() + 1),
        type: "application/json"
      }
    ])
    |> render_upload("manifest.json")

    assert render(view) =~ "The file is larger than 1 MiB."

    view |> element("#cancel-manifest") |> render_click()
    view |> element("#new-manifest") |> render_click()

    refute render(view) =~ "The file is larger than 1 MiB."
    view |> form("#manifest-upload") |> render_submit()

    assert has_element?(
             view,
             "#manifest-refusals li",
             "Choose a manifest or an ehos.yaml to upload."
           )
  end

  # D-39: a browser holds back a submit while a file waits, but a crafted one is answered.
  test "a submit sent while a refused file is held asks for a manifest", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/applications?new")

    view
    |> file_input("#manifest-upload", :manifest, [
      %{
        name: "manifest.json",
        content: String.duplicate(" ", Applications.max_manifest_bytes() + 1),
        type: "application/json"
      }
    ])
    |> render_upload("manifest.json")

    render_submit(view, "upload", %{})

    assert has_element?(
             view,
             "#manifest-refusals li",
             "Choose a manifest or an ehos.yaml to upload."
           )
  end

  test "submitting without a file asks for one", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/applications?new")

    view |> form("#manifest-upload") |> render_submit()

    assert has_element?(
             view,
             "#manifest-refusals li",
             "Choose a manifest or an ehos.yaml to upload."
           )
  end

  test "the upload is left with Cancel, and the list is still there", %{
    conn: conn,
    administrator: administrator
  } do
    submit_manifest!(administrator)
    {:ok, view, _html} = live(conn, ~p"/applications?new")
    assert has_element?(view, "#applications td", "office")

    view |> element("#cancel-manifest") |> render_click()

    assert_patch(view, ~p"/applications")
    refute has_element?(view, "#manifest-upload")
    assert has_element?(view, "#applications td", "office")
  end

  describe "the layout (D-223)" do
    @describetag evidence: "D-223"

    test "is a table card that says why it is empty, with registration in its head", %{
      conn: conn
    } do
      {:ok, view, _html} = live(conn, ~p"/applications")

      assert has_element?(view, "#object-header h1", "Applications")
      assert has_element?(view, "#applications-empty", "No applications.")
      assert has_element?(view, "#nav-applications[aria-current=page]")
      refute has_element?(view, "#applications-search")
    end

    test "the upload links to the check of an ehos.yaml", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/applications?new")

      assert has_element?(view, ~s(#open-ehos-yaml-check[href="/ehos-yaml"]))
    end

    test "past 8 applications the card has a search, which narrows the list by name", %{
      conn: conn,
      administrator: administrator
    } do
      suffix = System.unique_integer([:positive])

      for n <- 1..9 do
        renamed =
          manifest_fixture()
          |> Jason.encode!()
          |> String.replace("office", "app#{n}x#{suffix}")
          |> Jason.decode!()

        submit_manifest!(administrator, renamed)
      end

      {:ok, view, _html} = live(conn, ~p"/applications")
      assert has_element?(view, "#applications-search")

      view |> element("#applications-search") |> render_change(%{query: "app3x"})

      assert has_element?(view, "#applications td", "app3x#{suffix}")
      refute has_element?(view, "#applications td", "app4x#{suffix}")
    end
  end

  @tag evidence: "D-31"
  test "someone without ehos.application.register at the platform is sent away" do
    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")

    assert {:error, {:redirect, %{to: "/", flash: flash}}} =
             build_conn() |> log_in_person(operator) |> live(~p"/applications")

    assert flash["error"] =~ "ehos.application.register"
  end

  @tag evidence: "D-223"
  test "says what runs in production, the open previews and the last deployment of each", c do
    version = submit_manifest!(c.administrator)

    production =
      environment_fixture(%{
        name: "prod-#{System.unique_integer([:positive])}",
        type: "production"
      })

    image = "registry.example/office@sha256:" <> String.duplicate("ab", 32)

    deployment =
      Ehos.Repo.insert!(%Deployment{
        application_id: version.application_id,
        environment_id: production.id,
        manifest_version_id: version.id,
        image: image,
        image_digest: "sha256:" <> String.duplicate("ab", 32),
        manifest_digest: "sha256:" <> String.duplicate("0", 64),
        authority_digest: "sha256:" <> String.duplicate("0", 64),
        names: [],
        object: "office-#{production.name}",
        state: :active,
        deployed_by_id: c.administrator.id
      })

    {:ok, view, _html} = live(c.conn, ~p"/applications")

    row = "#applications-#{version.application_id}"
    assert has_element?(view, row, "#{production.name} sha256:abababababab")
    # The image opens the environment's page; the time says how long ago, and in full on hover.
    assert has_element?(
             view,
             ~s(#{row} a[href="/applications/office/environments/#{production.name}"]),
             "sha256:abababababab"
           )

    assert has_element?(
             view,
             ~s(#{row} time[title="#{Format.at(deployment.inserted_at)}"]),
             "just now"
           )
  end
end
