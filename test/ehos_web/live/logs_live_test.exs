defmodule EhosWeb.LogsLiveTest do
  # #464: the console's pages of logs, an application's in an environment and EHOS's own, read
  # through Ehos.Telemetry as the API reads (D-93, P-4): who may open them, the filters in the
  # address, older pages, and following.
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Ecto.Query
  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.AuthorityFixtures
  import Ehos.LogStore

  alias Ehos.Authority.RoleBinding
  alias Ehos.Repo

  @moduletag evidence: "D-93"
  @moduletag :capture_log

  setup %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    version = submit_manifest!(administrator)
    application = Repo.get!(Ehos.Applications.Application, version.application_id)
    staging = environment_fixture()
    production = environment_fixture()

    reader = person_fixture()

    binding =
      bind_role(
        reader,
        "ehos.application_administrator",
        {:application, application.id, staging.id}
      )

    %{
      conn: conn,
      administrator: administrator,
      reader: reader,
      binding: binding,
      application: application,
      staging: staging,
      production: production
    }
  end

  defp line(time, message, pod \\ "ledger-1"),
    do: %{"_time" => time, "_msg" => message, "k8s.pod.name" => pod}

  defp logs(c, environment, query \\ %{}),
    do:
      ~p"/applications/#{c.application.name}/logs?#{Map.put(query, :environment, environment.name)}"

  test "shows an environment's lines, newest first, and only the environments it may read", c do
    stub_log_store([
      line("2026-10-13T10:00:02Z", "started"),
      line("2026-10-13T10:00:01Z", "booting")
    ])

    {:ok, view, _html} = c.conn |> log_in_person(c.reader) |> live(logs(c, c.staging))

    assert has_element?(view, "#logs-#{c.staging.name}")
    refute has_element?(view, "#logs-#{c.production.name}")
    assert has_element?(view, "#log-lines tr", "started")
    assert has_element?(view, "#log-lines tr", "booting")
    refute has_element?(view, "#older-logs")
  end

  test "says what the page shows when the address names an environment it may not read", c do
    stub_log_store([])

    {:ok, view, _html} = c.conn |> log_in_person(c.reader) |> live(logs(c, c.production))

    assert has_element?(view, "#no-log-environment")
    refute has_element?(view, "#log-lines")
  end

  test "opens the first environment it may read when none is named, with the filters given", c do
    stub_log_store([])
    conn = log_in_person(c.conn, c.reader)

    assert {:error, {:live_redirect, %{to: to}}} =
             live(conn, ~p"/applications/#{c.application.name}/logs?#{[grep: "timeout"]}")

    assert to =~ "environment=#{c.staging.name}"
    assert to =~ "grep=timeout"
  end

  test "reads, and records, a page once when it is opened", c do
    stub_log_store([])
    {:ok, _view, _html} = c.conn |> log_in_person(c.reader) |> live(logs(c, c.staging))

    assert Repo.aggregate(
             from(e in Ehos.Audit.Event,
               where: e.action == "telemetry.read" and e.actor_id == ^c.reader.id
             ),
             :count
           ) == 1
  end

  test "reads with the filters in the address, and keeps them there", c do
    stub_log_store([])
    {:ok, view, _html} = c.conn |> log_in_person(c.reader) |> live(logs(c, c.staging))
    assert_received {:log_store, :query, _tenant, _stream, _first}

    view
    |> form("#log-filters", filters: %{since: "2h", grep: "boom"})
    |> render_submit()

    path = assert_patch(view)
    query = path |> URI.parse() |> Map.fetch!(:query) |> URI.decode_query()
    assert query == %{"environment" => c.staging.name, "grep" => "boom", "since" => "2h"}
    query = last_request()
    assert query =~ ~s(*"boom"*)
  end

  test "adds the older page under the lines shown", c do
    stub_log_store([
      line("2026-10-13T10:00:03Z", "c"),
      line("2026-10-13T10:00:02Z", "b"),
      line("2026-10-13T10:00:01Z", "a")
    ])

    {:ok, view, _html} =
      c.conn |> log_in_person(c.reader) |> live(logs(c, c.staging, %{limit: "2"}))

    # The page reads its own limit: the address's is not one of its filters.
    assert has_element?(view, "#log-lines tr", "c")
    refute has_element?(view, "#older-logs")

    # More lines than a page: the default page is a hundred.
    stub_log_store(
      for minute <- 1..0//-1, second <- 59..0//-1 do
        line("2026-10-13T09:0#{minute}:#{pad(second)}Z", "x#{minute}#{second}")
      end
    )

    {:ok, view, _html} = c.conn |> log_in_person(c.reader) |> live(logs(c, c.staging))
    assert has_element?(view, "#older-logs")

    stub_log_store([line("2026-10-13T08:00:00Z", "much older")])
    view |> element("#older-logs") |> render_click()

    assert has_element?(view, "#log-lines tr", "much older")
    older = last_request()
    assert older =~ "_time:<"
  end

  test "says when the store does not answer", c do
    stub_log_store_unavailable()
    {:ok, view, _html} = c.conn |> log_in_person(c.reader) |> live(logs(c, c.staging))
    assert has_element?(view, "#logs-refused", "did not answer")
  end

  test "follows new lines at the top, and says when following stops", c do
    stub_log_store([line("2026-10-13T10:00:00Z", "first")])
    {:ok, view, _html} = c.conn |> log_in_person(c.reader) |> live(logs(c, c.staging))

    stub_log_store([line("2026-10-13T10:00:05Z", "a new line")])
    view |> element("#follow-logs") |> render_click()

    # The test's store ends its tail at once, which the page reads as the store stopping.
    assert_eventually(fn -> has_element?(view, "#log-lines tr", "a new line") end)
    assert_eventually(fn -> render(view) =~ "the log store stopped answering" end)
    assert has_element?(view, "#follow-logs")
  end

  test "says why the card is empty, and shows a followed line in place of the sentence", c do
    stub_log_store([])
    {:ok, view, _html} = c.conn |> log_in_person(c.reader) |> live(logs(c, c.staging))

    assert has_element?(view, "#log-lines-empty #no-log-lines", "No log lines in this range")
    assert has_element?(view, "#log-lines-explained", "EHOS keeps the lines for 7 days")

    stub_log_store([line("2026-10-13T10:00:05Z", "a new line")])
    view |> element("#follow-logs") |> render_click()

    assert_eventually(fn -> has_element?(view, "#log-lines tr", "a new line") end)
    refute has_element?(view, "#log-lines-empty")
  end

  test "is closed to someone who may read no environment of the application", c do
    stranger = person_fixture()
    stub_log_store([])

    assert {:error, {:redirect, _to}} =
             c.conn |> log_in_person(stranger) |> live(logs(c, c.staging))
  end

  test "reads nothing once the binding is removed", c do
    stub_log_store([line("2026-10-13T10:00:00Z", "first")])
    {:ok, view, _html} = c.conn |> log_in_person(c.reader) |> live(logs(c, c.staging))

    Repo.delete!(%RoleBinding{id: c.binding.id})
    view |> form("#log-filters", filters: %{grep: "x"}) |> render_submit()

    assert has_element?(view, "#logs-refused", "You cannot read these logs")
  end

  test "is linked from the application's environment tab", c do
    stub_log_store([])

    {:ok, view, _html} =
      c.conn
      |> log_in_person(c.reader)
      |> live(~p"/applications/#{c.application.name}/environments/#{c.staging.name}")

    assert has_element?(view, "#environment-logs[href='#{logs(c, c.staging)}']")
  end

  test "offers the environment's deployments, and says what is wrong with a filter", c do
    image = "ghcr.io/empoweredhouse/office@sha256:" <> String.duplicate("ab", 32)

    deployment =
      Repo.insert!(%Ehos.Deployments.Deployment{
        application_id: c.application.id,
        environment_id: c.staging.id,
        manifest_version_id: Repo.one!(from v in Ehos.Applications.ManifestVersion, limit: 1).id,
        image: image,
        image_digest: "sha256:" <> String.duplicate("ab", 32),
        manifest_digest: "sha256:" <> String.duplicate("0", 64),
        authority_digest: "sha256:" <> String.duplicate("0", 64),
        names: [],
        object: "office-#{c.staging.name}",
        state: :active,
        deployed_by_id: c.administrator.id
      })

    stub_log_store([])
    {:ok, view, _html} = c.conn |> log_in_person(c.reader) |> live(logs(c, c.staging))

    assert has_element?(
             view,
             "#log-filters option[value='#{deployment.id}']",
             "sha256:abababababab"
           )

    view |> form("#log-filters", filters: %{deployment: deployment.id}) |> render_submit()
    query = last_request()
    assert query =~ ~s(ehos.image:="#{String.duplicate("ab", 16)}")

    view |> form("#log-filters", filters: %{since: "soon"}) |> render_submit()
    assert has_element?(view, "#logs-refused", "Since is a duration")
  end

  describe "EHOS's own logs" do
    test "read with filters in the address, older pages, and following", c do
      stub_log_store(
        for minute <- 1..0//-1, second <- 59..0//-1 do
          line("2026-10-13T09:0#{minute}:#{pad(second)}Z", "ehos #{minute}#{second}")
        end
      )

      {:ok, view, _html} =
        c.conn |> log_in_person(c.administrator) |> live(~p"/installation/logs")

      view |> form("#log-filters", filters: %{grep: "ehos"}) |> render_submit()
      path = assert_patch(view)
      assert path =~ "grep=ehos"

      view |> element("#older-logs") |> render_click()
      query = last_request()
      assert query =~ "_time:<"

      view |> element("#follow-logs") |> render_click()
      assert_eventually(fn -> render(view) =~ "the log store stopped answering" end)
    end

    test "are read at the whole platform, under Installation in the menu", c do
      stub_log_store([line("2026-10-13T10:00:00Z", "operator up", "ehos-operator-1")])

      {:ok, view, _html} =
        c.conn |> log_in_person(c.administrator) |> live(~p"/installation/logs")

      assert has_element?(view, "#nav-installation[aria-current=page]")
      assert has_element?(view, "#object-tab-logs[aria-current=page]")
      assert has_element?(view, "#log-lines tr", "operator up")
      refute has_element?(view, "#log-filters select")
      assert_received {:log_store, :query, :platform, %{"ehos.application" => "ehos"}, _logsql}
    end

    test "are closed to someone bound on an application only", c do
      assert {:error, {:redirect, _to}} =
               c.conn |> log_in_person(c.reader) |> live(~p"/installation/logs")
    end
  end

  describe "the security logs (D-244)" do
    test "are read at the whole platform, under the installation's tab Logs", c do
      stub_log_store([line("2026-10-13T10:00:00Z", "GET /", "ehos-ingress-traefik-1")])

      {:ok, view, _html} =
        c.conn |> log_in_person(c.administrator) |> live(~p"/installation/logs/security")

      assert has_element?(view, "#object-tab-logs[aria-current=page]")
      assert has_element?(view, "#log-lines tr", "GET /")
      assert has_element?(view, "#logs-source a[href='/installation/logs']")
      assert_received {:log_store, :query, :security, %{"ehos.source" => "security"}, _logsql}
    end

    # D-245: a server's own line comes from no pod.
    @tag evidence: "D-245"
    test "show the name of the node where a line comes from no pod", c do
      stub_log_store([
        %{
          "_time" => "2026-12-23T10:00:00Z",
          "_msg" => "operator1 : PWD=/ ; USER=root ; COMMAND=/bin/ls",
          "k8s.node.name" => "server-1"
        }
      ])

      {:ok, view, _html} =
        c.conn |> log_in_person(c.administrator) |> live(~p"/installation/logs/security")

      assert has_element?(view, "#log-lines tr", "server-1")
    end

    test "are offered from EHOS's own logs", c do
      stub_log_store([])

      {:ok, view, _html} =
        c.conn |> log_in_person(c.administrator) |> live(~p"/installation/logs")

      assert has_element?(view, "#logs-source a[href='/installation/logs/security']")
    end

    test "are closed to someone bound on an application only", c do
      assert {:error, {:redirect, _to}} =
               c.conn |> log_in_person(c.reader) |> live(~p"/installation/logs/security")
    end

    # A path can hold a token of an application's link (D-102, D-244).
    test "are closed to the platform operator, whose EHOS's own logs offer no link to them", c do
      operator = person_fixture()
      bind_role(operator, "ehos.platform_operator")
      stub_log_store([])

      assert {:error, {:redirect, _to}} =
               c.conn |> log_in_person(operator) |> live(~p"/installation/logs/security")

      {:ok, view, _html} = c.conn |> log_in_person(operator) |> live(~p"/installation/logs")
      refute has_element?(view, "#logs-source")
    end
  end

  # The LogsQL of the store's last reading: a page is read when it is rendered and again once it
  # connects.
  defp last_request(last \\ nil) do
    receive do
      {:log_store, :query, _tenant, _stream, logsql} -> last_request(logsql)
    after
      0 -> last || flunk("the store was not asked")
    end
  end

  defp pad(number), do: number |> Integer.to_string() |> String.pad_leading(2, "0")

  defp assert_eventually(check, tries \\ 50) do
    cond do
      check.() -> :ok
      tries == 0 -> flunk("it did not happen")
      true -> Process.sleep(20) && assert_eventually(check, tries - 1)
    end
  end
end
