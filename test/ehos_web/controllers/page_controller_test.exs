defmodule EhosWeb.PageControllerTest do
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures

  test "GET / serves the EHOS home page", %{conn: conn} do
    conn = get(conn, ~p"/")

    assert html_response(conn, 200) =~ "Software your company owns"
  end

  describe "Home (D-223)" do
    @describetag evidence: "D-223"

    test "shows what waits for the person and the applications they hold a role in", %{
      conn: conn
    } do
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")
      version = submit_manifest!(administrator)
      staging = environment_fixture(%{name: "staging-#{System.unique_integer([:positive])}"})
      owner = person_fixture()
      bind_role(owner, "ehos.application_administrator", {:application, version.application_id})
      bind_role(owner, "ehos.data_reader", {:application, version.application_id, staging.id})

      document = conn |> log_in_person(owner) |> get(~p"/") |> html_response(200) |> document()

      assert text(document, "#object-header h1") == "Home"
      assert text(document, "#for-you-empty") =~ "Nothing waits for you."
      assert text(document, "#your-applications-office") =~ "ehos.application_administrator"
      assert text(document, "#your-applications-office") =~ "ehos.data_reader"
      assert text(document, "#your-applications-office") =~ "every environment, #{staging.name}"
      assert count(document, ~s(#your-applications-office a[href="/applications/office"])) == 1
      assert count(document, "#nav-home[aria-current=page]") == 1
      # #2366: nothing of office runs or was deployed where the owner may read its deployments.
      assert text(document, "#your-applications-office") =~ "Nothing deployed"
      assert text(document, "#your-applications-office") =~ "Never"
    end

    test "says what runs in production, or nothing to a person who may not read it", %{conn: conn} do
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")
      version = submit_manifest!(administrator)

      production =
        environment_fixture(%{
          name: "prod-#{System.unique_integer([:positive])}",
          type: "production"
        })

      deployment!(administrator, version, production, :active)
      owner = person_fixture()
      bind_role(owner, "ehos.application_administrator", {:application, version.application_id})
      log_reader = person_fixture()
      bind_role(log_reader, "ehos.log_reader", {:application, version.application_id})

      owned = conn |> log_in_person(owner) |> get(~p"/") |> html_response(200) |> document()
      read = conn |> log_in_person(log_reader) |> get(~p"/") |> html_response(200) |> document()

      assert text(owned, "#your-applications-office") =~ "#{production.name} sha256:abababababab"

      assert count(
               owned,
               ~s(#your-applications-office a[href="/applications/office/environments/#{production.name}"])
             ) == 1

      refute text(read, "#your-applications-office") =~ "sha256:"
      refute text(read, "#your-applications-office") =~ "Nothing deployed"
      refute text(read, "#your-applications-office") =~ "Never"
      assert text(read, "#your-applications-office") =~ "—"
    end

    test "lists each application to a person who cannot open the list of applications", %{
      conn: conn
    } do
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")
      reader = person_fixture()

      suffix = System.unique_integer([:positive])

      names =
        for n <- 1..6 do
          name = "home#{n}x#{suffix}"

          renamed =
            manifest_fixture()
            |> Jason.encode!()
            |> String.replace("office", name)
            |> Jason.decode!()

          version = submit_manifest!(administrator, renamed)
          bind_role(reader, "ehos.log_reader", {:application, version.application_id})
          name
        end

      document = conn |> log_in_person(reader) |> get(~p"/") |> html_response(200) |> document()

      for name <- names, do: assert(count(document, "#your-applications-#{name}") == 1)
      assert count(document, "#your-applications-all") == 0
    end

    test "links an approver to all their decisions, the agreements given too, when nothing waits",
         %{conn: conn} do
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")
      version = submit_manifest!(administrator)
      owner = person_fixture()
      bind_role(owner, "ehos.process_owner", {:application, version.application_id})

      document = conn |> log_in_person(owner) |> get(~p"/") |> html_response(200) |> document()

      assert text(document, "#for-you-empty") =~ "Nothing waits for you."
      assert count(document, ~s(#for-you-all[href="/promotions"])) == 1
    end

    test "links any person with the console to the check of an ehos.yaml", %{conn: conn} do
      document =
        conn |> log_in_person(person_fixture()) |> get(~p"/") |> html_response(200) |> document()

      assert count(document, ~s(#check-an-ehos-yaml[href="/ehos-yaml"])) == 1
      assert count(document, "#for-you-all") == 0
    end

    test "leads a person who manages role bindings in one environment only to their application",
         %{conn: conn} do
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")
      version = submit_manifest!(administrator)
      staging = environment_fixture(%{name: "staging-#{System.unique_integer([:positive])}"})
      binder = person_fixture()

      bind_role(
        binder,
        "ehos.application_administrator",
        {:application, version.application_id, staging.id}
      )

      document = conn |> log_in_person(binder) |> get(~p"/") |> html_response(200) |> document()

      # The menu has no Role bindings and no Applications for them: the application's Access tab
      # is their way to the role bindings, and this link their way to the application.
      assert count(document, "#nav-applications") == 0
      assert count(document, ~s(#your-applications-office a[href="/applications/office"])) == 1
      assert text(document, "#your-applications-office") =~ staging.name
    end

    test "shows a deployment that failed in the person's application until one succeeds there", %{
      conn: conn
    } do
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")
      version = submit_manifest!(administrator)
      staging = environment_fixture(%{name: "staging-#{System.unique_integer([:positive])}"})
      owner = person_fixture()
      bind_role(owner, "ehos.application_administrator", {:application, version.application_id})
      failed = deployment!(administrator, version, staging, :failed)

      document = conn |> log_in_person(owner) |> get(~p"/") |> html_response(200) |> document()

      row = "#for-you-failure-#{failed.id}"
      assert text(document, row) =~ "The deployment of office failed in #{staging.name}"
      assert text(document, row) =~ "Failed deployment"

      assert count(
               document,
               ~s(#{row} a[href="/applications/office/environments/#{staging.name}"])
             ) == 1

      deployment!(administrator, version, staging, :active)

      document =
        build_conn() |> log_in_person(owner) |> get(~p"/") |> html_response(200) |> document()

      assert count(document, row) == 0
      assert text(document, "#for-you-empty") =~ "Nothing waits for you."
    end

    test "shows the 5 newest failed deployments and says how many more there are", %{conn: conn} do
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")
      version = submit_manifest!(administrator)
      owner = person_fixture()
      bind_role(owner, "ehos.application_administrator", {:application, version.application_id})

      [oldest | _] =
        for n <- 6..1//-1 do
          staging = environment_fixture(%{name: "staging-#{System.unique_integer([:positive])}"})
          failed = deployment!(administrator, version, staging, :failed)

          failed
          |> Ecto.Changeset.change(updated_at: DateTime.add(DateTime.utc_now(), -n, :hour))
          |> Ehos.Repo.update!()
        end

      document = conn |> log_in_person(owner) |> get(~p"/") |> html_response(200) |> document()

      assert count(document, "#for-you-table [id^=for-you-failure-]") == 5
      assert count(document, "#for-you-failure-#{oldest.id}") == 0

      assert text(document, "#for-you-more") =~
               "1 more failed deployment is on the pages of your applications."
    end

    test "offers to extend an ephemeral environment in the last quarter of its life", %{
      conn: conn
    } do
      administrator = person_fixture()
      bind_role(administrator, "ehos.administrator")
      version = submit_manifest!(administrator)
      owner = person_fixture()
      bind_role(owner, "ehos.application_administrator", {:application, version.application_id})
      now = DateTime.utc_now(:second)

      ending =
        Ehos.Repo.insert!(%Ehos.Environments.Environment{
          name: "office-pr-#{System.unique_integer([:positive])}",
          type: :ephemeral,
          application_id: version.application_id,
          template_id:
            Ehos.Repo.insert!(%Ehos.Environments.Template{
              name: "home-#{System.unique_integer([:positive])}"
            }).id,
          inserted_at: DateTime.add(now, -95, :hour),
          expires_at: DateTime.add(now, 5 * 3600 + 1800, :second)
        })

      document = conn |> log_in_person(owner) |> get(~p"/") |> html_response(200) |> document()

      row = "#for-you-ending-#{ending.id}"

      assert text(document, row) =~
               "The ephemeral environment #{ending.name} of office ends in 5 hours"

      assert text(document, row) =~ "Ends soon"

      assert text(document, ~s(#{row} a[href="/installation/environments/#{ending.name}"])) ==
               "Extend"
    end

    test "says how a person gets an application when they hold no role in one", %{conn: conn} do
      document =
        conn |> log_in_person(person_fixture()) |> get(~p"/") |> html_response(200) |> document()

      assert text(document, "#your-applications-empty") =~ "You hold no role in an application"
      assert count(document, "#your-applications-foot") == 0
    end
  end

  test "GET / forbids scripts and frames from any other origin", %{conn: conn} do
    conn = get(conn, ~p"/")

    [policy] = get_resp_header(conn, "content-security-policy")
    assert policy =~ "default-src 'self'"
    assert policy =~ "frame-ancestors 'none'"
    refute policy =~ "unsafe-inline"
  end

  test "GET / offers someone signed out only to log in", %{conn: conn} do
    document = conn |> get(~p"/") |> html_response(200) |> LazyHTML.from_document()

    assert LazyHTML.query(document, "#log-in") |> Enum.count() == 1
    assert LazyHTML.query(document, "#navigation") |> Enum.empty?()
  end

  @tag evidence: "D-31"
  test "GET / shows someone signed in the pages they may open, and only those", %{conn: conn} do
    registrar = person_fixture()
    bind_role(registrar, "ehos.application_administrator")

    document =
      conn
      |> log_in_person(registrar)
      |> get(~p"/")
      |> html_response(200)
      |> LazyHTML.from_document()

    assert LazyHTML.query(document, "#nav-applications") |> Enum.count() == 1
    assert LazyHTML.query(document, "#nav-people") |> Enum.empty?()
    assert LazyHTML.query(document, "#log-out") |> Enum.count() == 1
  end

  defp document(html), do: LazyHTML.from_document(html)

  # The text with its runs of white space as one space, as a reader sees it.
  defp text(document, selector),
    do:
      document |> LazyHTML.query(selector) |> LazyHTML.text() |> String.split() |> Enum.join(" ")

  defp count(document, selector), do: document |> LazyHTML.query(selector) |> Enum.count()

  defp deployment!(administrator, version, environment, state) do
    Ehos.Repo.insert!(%Ehos.Deployments.Deployment{
      application_id: version.application_id,
      environment_id: environment.id,
      manifest_version_id: version.id,
      image: "registry.example/office@sha256:" <> String.duplicate("ab", 32),
      image_digest: "sha256:" <> String.duplicate("ab", 32),
      manifest_digest: "sha256:" <> String.duplicate("0", 64),
      authority_digest: "sha256:" <> String.duplicate("0", 64),
      names: [],
      object: "office-#{environment.name}",
      state: state,
      deployed_by_id: administrator.id
    })
  end
end
