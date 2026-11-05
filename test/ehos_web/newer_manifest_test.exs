defmodule EhosWeb.NewerManifestTest do
  # #895: while EHOS is upgraded, a pod of the release before reads what a pod of the new one
  # stored. A manifest of a version it does not read is answered with 503 and why, not an error.
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  alias Ehos.Applications.Manifest
  alias Ehos.Repo

  @newer "ehos.manifest/v9999"

  setup %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator)

    # As a newer release would store it: a version this one does not read.
    canonical = version.canonical |> Jason.decode!() |> Map.put("schema", @newer)
    version |> Ecto.Changeset.change(canonical: Jason.encode!(canonical)) |> Repo.update!()

    %{conn: log_in_person(conn, administrator), canonical: canonical}
  end

  test "its authority form is not this release's to say", %{canonical: canonical} do
    error = assert_raise Manifest.NewerVersion, fn -> Manifest.authority_form(canonical) end

    assert Plug.Exception.status(error) == 503
    assert Exception.message(error) =~ "the manifest is an #{@newer}, newer than this EHOS"
    assert Exception.message(error) =~ "reads up to #{List.last(Manifest.versions())}"
  end

  test "a page that shows it answers 503 and says an upgrade is under way", %{conn: conn} do
    # The Roles tab reads the manifest's roles (#1222: the page's own address shows the builds).
    {503, _headers, body} =
      assert_error_sent 503, fn -> get(conn, ~p"/applications/office?#{[tab: "roles"]}") end

    assert body =~ "newer than this EHOS"
    assert body =~ "try again once the upgrade has finished"
  end

  test "a manifest that names no version, or none later than this release's, is still an error" do
    for schema <- [
          "other",
          "ehos.manifest/v",
          "ehos.manifest/v0",
          "ehos.manifest/vfoo",
          "ehos.manifest/v1x",
          "ehos.manifest/v+9",
          "ehos.manifest/v99999"
        ] do
      assert_raise FunctionClauseError, fn -> Manifest.authority_form(%{"schema" => schema}) end
    end
  end
end
