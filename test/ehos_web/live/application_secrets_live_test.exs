defmodule EhosWeb.ApplicationSecretsLiveTest do
  # #503: an application's secrets on its page, in each environment's tab (D-99, D-103): set and
  # deleted by whoever manages them, listed for a deployer too, and never a value on the page
  # (FM-24).
  use EhosWeb.ConnCase, async: true, group: :office_application

  import Phoenix.LiveViewTest
  import Ehos.AccountsFixtures
  import Ehos.OpenBao
  import Ehos.AuthorityFixtures
  import Ehos.MigrationsFixtures
  import Ehos.ClusterMocks

  alias Ehos.Accounts.Scope
  alias Ehos.Applications
  alias Ehos.Deployments
  alias Ehos.Environments.Templates
  alias Ehos.Repo

  # An environment's page reads its state from the cluster when it opens.
  setup do: mock_environment_status_not_found()

  @moduletag evidence: "D-103"
  @moduletag :capture_log

  @value "page-must-never-show-this"

  setup %{conn: conn} do
    administrator = person_fixture()
    bind_role(administrator, "ehos.administrator")
    submit_manifest!(administrator)
    environment = environment_fixture(%{name: "staging", type: "production"})

    stub_openbao()

    %{
      conn: conn,
      administrator: administrator,
      environment: environment,
      application: Applications.get_application_by_name("office")
    }
  end

  test "an administrator sets a secret, sees its version and who set it, never the value, and deletes it",
       c do
    {:ok, view, _html} =
      live(
        log_in_person(c.conn, c.administrator),
        ~p"/applications/office/secrets?environment=staging"
      )

    assert has_element?(view, "#no-secrets")
    # #758: what setting one does to what runs, in production too.
    assert has_element?(view, "#secrets-explained", "restarts the deployments in force here")
    assert has_element?(view, "#secrets-explained", "No promotion is necessary")

    # D-223: the form opens under the head of the card, and the list stays.
    view |> element("#new-secret") |> render_click()
    assert has_element?(view, "#secrets #secret-setting #secret-form")
    refute has_element?(view, "#new-secret")

    html =
      view
      |> form("#secret-form", secret: %{name: "smtp_password", value: @value})
      |> render_submit()

    assert_patch(view, ~p"/applications/office/secrets?#{[environment: "staging"]}")
    refute html =~ @value
    assert render(view) =~ "You set the secret smtp_password in staging, version 1."
    assert has_element?(view, "#secret-smtp_password", c.administrator.email)
    # The form is emptied: no value stays in it.
    refute render(view) =~ @value

    assert has_element?(
             view,
             "#delete-secret-smtp_password[data-confirm*='You cannot undo this.']"
           )

    view |> element("#delete-secret-smtp_password") |> render_click()
    assert has_element?(view, "#no-secrets")
  end

  test "a deployer sees the list but no form and no delete button", c do
    {:ok, _} =
      Deployments.set_secret(
        Scope.for_person(c.administrator),
        "office",
        {:environment, "staging"},
        "smtp_password",
        @value
      )

    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")

    {:ok, view, html} =
      live(
        log_in_person(c.conn, operator),
        ~p"/applications/office/secrets?environment=staging"
      )

    assert has_element?(view, "#secret-smtp_password")
    refute has_element?(view, "#new-secret")
    refute has_element?(view, "#delete-secret-smtp_password")
    refute html =~ @value

    # The form's address takes them to the tab's (#688), which is gathered once (#699).
    assert {:error, {:live_redirect, %{to: "/applications/office/secrets?environment=staging"}}} =
             live(
               log_in_person(c.conn, operator),
               ~p"/applications/office/secrets?#{[environment: "staging", set: "secret"]}"
             )

    {_html, read} =
      Ehos.Queries.made_by(view.pid, fn ->
        render_patch(
          view,
          ~p"/applications/office/secrets?#{[environment: "staging", set: "secret"]}"
        )
      end)

    assert_patch(view, ~p"/applications/office/secrets?#{[environment: "staging"]}")
    assert Enum.count(read, &(&1 == "secrets")) == 1
  end

  # #688, and the review of #700: someone with no tab to show is taken from a form's address too:
  # one who may deploy the application, which has no environment left.
  test "a form's address, for someone with no tab, is the application's", c do
    mock_delete_environment("staging")

    {:ok, _} =
      Ehos.EnvironmentLifecycle.remove(
        Scope.for_person(c.administrator),
        c.environment,
        "staging"
      )

    deployer = person_fixture()
    bind_role(deployer, "ehos.platform_operator", {:application, c.application.id})

    {:ok, view, _html} = live(log_in_person(c.conn, deployer), ~p"/applications/office")
    assert has_element?(view, "#object-tab-overview[aria-current='page']")

    assert {:error, {:live_redirect, %{to: "/applications/office"}}} =
             live(log_in_person(c.conn, deployer), ~p"/applications/office?#{[set: "secret"]}")
  end

  test "an invalid name is said under the name, and the form keeps neither field", c do
    {:ok, view, _html} =
      live(
        log_in_person(c.conn, c.administrator),
        ~p"/applications/office/secrets?#{[environment: "staging", set: "secret"]}"
      )

    view
    |> form("#secret-form", secret: %{name: "DATABASE_URL", value: @value})
    |> render_submit()

    # The form stays, with the reason under the name; the value is gone (D-99), and the name too,
    # as it may be a value pasted in the wrong field.
    assert has_element?(
             view,
             "#secret_name-errors",
             "The name of the secret is not valid. It must be a lowercase word"
           )

    refute render(view) =~ "DATABASE_URL"
    refute has_element?(view, "#flash-error")
    refute render(view) =~ @value

    view |> element("#back-to-secrets") |> render_click()
    assert has_element?(view, "#no-secrets")
  end

  # #503's second review: an exit, as a pool's checkout that timed out is, would have ended the
  # process with the event, value and all, in its crash report.
  test "a setting that exits is told as the store's failure, and the value is in no log", c do
    {:ok, view, _html} =
      live(
        log_in_person(c.conn, c.administrator),
        ~p"/applications/office/secrets?#{[environment: "staging", set: "secret"]}"
      )

    mock_session_exiting()

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        html =
          view
          |> form("#secret-form", secret: %{name: "smtp_password", value: @value})
          |> render_submit()

        assert html =~ "The secret store did not answer, so EHOS did not make the change."
      end)

    assert log =~ "Setting a secret failed: exit"
    refute log =~ @value
    view |> element("#back-to-secrets") |> render_click()
    assert has_element?(view, "#no-secrets")
  end

  # #506's review: a crash in the handler after the setting would end the view with the form's
  # event, value and all, as its crash report's last message. The guard logs the kind and where it
  # was, never the value, and goes on with the socket it had, told to look before setting again.
  test "a crash in a secret's form is logged without the value, and the page goes on", c do
    {:ok, view, _html} =
      live(
        log_in_person(c.conn, c.administrator),
        ~p"/applications/office/secrets?environment=staging"
      )

    socket = %Phoenix.LiveView.Socket{assigns: %{__changed__: %{}, flash: %{}}}

    log =
      ExUnit.CaptureLog.capture_log(fn ->
        assert {:noreply, raised} =
                 EhosWeb.ApplicationLive.Tabs.guard_secret_event(socket, fn ->
                   raise ArgumentError, "rendering failed for #{@value}"
                 end)

        assert raised.assigns.flash["error"] =~ "Check the list before you set the value again"

        assert {:noreply, _exited} =
                 EhosWeb.ApplicationLive.Tabs.guard_secret_event(socket, fn ->
                   exit({:boom, @value})
                 end)
      end)

    assert log =~ "A secret's form failed: ArgumentError"
    assert log =~ "A secret's form failed: exit"
    assert log =~ "application_secrets_live_test.exs"
    refute log =~ @value
    assert render(view) =~ "staging"
  end

  # D-98, D-99: a template's defaults for the application, on a tab of their own (#767), each
  # environment template with the number of the application's previews made from it (#1134,
  # #2386).
  test "an administrator sets a template's default, sees who set it, never the value, and deletes it",
       c do
    {:ok, sandbox} =
      Templates.create(Scope.for_person(c.administrator), %{"name" => "sandbox"})

    review = "review-#{System.unique_integer([:positive])}"
    {:ok, _review} = Templates.create(Scope.for_person(c.administrator), %{"name" => review})
    made_from(sandbox, c.application)

    # An ephemeral environment of another application, made from it too, is not this page's.
    other =
      submit_manifest!(
        c.administrator,
        rename_manifest(manifest_fixture(), "ledger#{System.unique_integer([:positive])}")
      )

    made_from(sandbox, Repo.preload(other, :application).application)

    conn = log_in_person(c.conn, c.administrator)
    {:ok, view, _html} = live(conn, ~p"/applications/office")
    refute has_element?(view, "#template-defaults")

    {:ok, view, _html} =
      view
      |> element("#object-tab-previews")
      |> render_click()
      |> follow_redirect(conn, ~p"/applications/office/previews")

    assert has_element?(view, "#no-defaults-sandbox")
    # #2386: the tab shows the template with the most previews of the application, and counts
    # only the application's own.
    assert has_element?(view, "#previews-explained", "Production never gets it")
    assert has_element?(view, "#template-switch-sandbox[aria-current=page]", "1 preview")
    assert has_element?(view, "#template-switch-#{review}", "0 previews")
    assert has_element?(view, "#template-previews", "See the 1 preview")

    # The tab opens the form in its place, and shows again once it is set.
    view |> element("#new-default") |> render_click()
    refute has_element?(view, "#template-defaults")

    html =
      view
      |> form("#default-form",
        default: %{template: "sandbox", name: "smtp_password", value: @value}
      )
      |> render_submit()

    assert_patch(
      view,
      ~p"/applications/office/previews?#{[template: "sandbox"]}"
    )

    refute html =~ @value

    assert render(view) =~
             "You set the secret smtp_password for environment template sandbox, version 1."

    assert has_element?(view, "#default-sandbox-smtp_password", c.administrator.email)

    view |> element("#delete-default-sandbox-smtp_password") |> render_click()
    assert has_element?(view, "#no-defaults-sandbox")
  end

  # #2386: the tab shows one environment template at a time; a secret set for another goes back to
  # that template's address.
  test "another environment template is chosen in the tab, and its form starts on it", c do
    {:ok, sandbox} =
      Templates.create(Scope.for_person(c.administrator), %{"name" => "sandbox"})

    # The template with a preview of the application is the one the tab shows first.
    made_from(sandbox, c.application)

    review = "review-#{System.unique_integer([:positive])}"
    {:ok, _review} = Templates.create(Scope.for_person(c.administrator), %{"name" => review})

    {:ok, view, _html} =
      live(
        log_in_person(c.conn, c.administrator),
        ~p"/applications/office/previews"
      )

    assert has_element?(view, "#template-switch-sandbox[aria-current=page]")

    view |> element("#template-switch-#{review}") |> render_click()
    assert_patch(view, ~p"/applications/office/previews?#{[template: review]}")
    assert has_element?(view, "#previews-explained", review)
    assert has_element?(view, "#no-defaults-#{review}")

    view |> element("#new-default") |> render_click()
    assert has_element?(view, "#default_template option[value='#{review}'][selected]")

    view
    |> form("#default-form", default: %{name: "smtp_password", value: @value})
    |> render_submit()

    assert_patch(view, ~p"/applications/office/previews?#{[template: review]}")
    assert has_element?(view, "#default-#{review}-smtp_password")
    refute has_element?(view, "#default-sandbox-smtp_password")

    # An address that names no template there shows the default one.
    {:ok, view, _html} =
      live(
        log_in_person(c.conn, c.administrator),
        ~p"/applications/office/previews?#{[template: "removed-long-ago"]}"
      )

    assert has_element?(view, "#template-switch-sandbox[aria-current=page]")
  end

  test "an invalid name sent with no form shown is said in the flash", c do
    {:ok, view, _html} =
      live(
        log_in_person(c.conn, c.administrator),
        ~p"/applications/office/secrets?#{[environment: "staging"]}"
      )

    render_submit(view, "set_secret", %{
      "secret" => %{"name" => "DATABASE_URL", "value" => @value}
    })

    assert has_element?(view, "#flash-error", "The name of the secret is not valid.")
    refute render(view) =~ @value
  end

  @tag evidence: "#1593"
  test "a secret set while an upgrade rolls out past this release says so in the flash", c do
    {:ok, view, _html} =
      live(
        log_in_person(c.conn, c.administrator),
        ~p"/applications/office/secrets?#{[environment: "staging"]}"
      )

    apply_unknown_migration()

    render_submit(view, "set_secret", %{
      "secret" => %{"name" => "smtp_password", "value" => @value}
    })

    assert has_element?(view, "#flash-error", "An upgrade of EHOS is in progress")
    refute render(view) =~ @value
  end

  test "an empty value of a default is said under the value, with the name kept", c do
    {:ok, _template} =
      Templates.create(Scope.for_person(c.administrator), %{"name" => "sandbox"})

    {:ok, view, _html} =
      live(
        log_in_person(c.conn, c.administrator),
        ~p"/applications/office/previews?#{[set: "default"]}"
      )

    view
    |> form("#default-form", default: %{template: "sandbox", name: "smtp_password", value: ""})
    |> render_submit()

    assert has_element?(view, "#default_value-errors", "The value of the secret is not valid.")
    assert has_element?(view, "#default_name[value='smtp_password']")
    refute has_element?(view, "#flash-error")
  end

  # The defaults are read again when their form is left, as they may have changed meanwhile.
  test "lists the defaults again when the default's form is left", c do
    {:ok, _template} =
      Templates.create(Scope.for_person(c.administrator), %{"name" => "sandbox"})

    {:ok, view, _html} =
      live(
        log_in_person(c.conn, c.administrator),
        ~p"/applications/office/previews?#{[set: "default"]}"
      )

    view |> element("#back-to-defaults") |> render_click()

    assert_patch(view, ~p"/applications/office/previews")
    assert has_element?(view, "#template-defaults")
  end

  # The review of #699: a secret set by someone whose binding goes as it is set, whose tab is then
  # no longer theirs, leads to the application's page, gathered inside the event's guard (#506).
  test "a secret set as its tab is taken goes to the application's page", c do
    {:ok, view, _html} =
      live(
        log_in_person(c.conn, c.administrator),
        ~p"/applications/office/secrets?#{[environment: "staging", set: "secret"]}"
      )

    mock_write_taking_the_role()

    view
    |> form("#secret-form", secret: %{name: "smtp_password", value: @value})
    |> render_submit()

    assert {"/applications/office", flash} = assert_redirect(view)
    assert flash["error"] =~ "can no longer see"
    refute inspect(flash) =~ @value
  end

  # #699: a secret refused to someone no longer managing them leaves its form, and its address.
  test "a secret refused to someone no longer managing secrets goes back to the tab's address",
       c do
    {:ok, view, _html} =
      live(
        log_in_person(c.conn, c.administrator),
        ~p"/applications/office/secrets?#{[environment: "staging", set: "secret"]}"
      )

    Ehos.Repo.delete_all(Ehos.Authority.RoleBinding)
    bind_role(c.administrator, "ehos.platform_operator")

    # The tab is gathered once, inside the event's guard, and not again by the patch (#506).
    {_html, read} =
      Ehos.Queries.made_by(view.pid, fn ->
        view
        |> form("#secret-form", secret: %{name: "smtp_password", value: @value})
        |> render_submit()
      end)

    assert Enum.count(read, &(&1 == "secrets")) == 1
    assert_patch(view, ~p"/applications/office/secrets?#{[environment: "staging"]}")
    assert has_element?(view, "#flash-error", "a role that grants ehos.secret.manage")
    refute has_element?(view, "#secret-form")
    refute render(view) =~ @value
  end

  # A refusal that leaves the person no defaults to see shows the versions, not a form of nothing.
  test "a default refused to someone no longer managing secrets is said, not a crash", c do
    {:ok, sandbox} =
      Templates.create(Scope.for_person(c.administrator), %{"name" => "sandbox"})

    made_from(sandbox, c.application)

    {:ok, view, _html} =
      live(
        log_in_person(c.conn, c.administrator),
        ~p"/applications/office/previews?#{[set: "default"]}"
      )

    Ehos.Repo.delete_all(Ehos.Authority.RoleBinding)
    bind_role(c.administrator, "ehos.platform_operator")

    view
    |> form("#default-form",
      default: %{template: "sandbox", name: "smtp_password", value: @value}
    )
    |> render_submit()

    assert has_element?(view, "#flash-error", "needs ehos.secret.manage")
    # The form's address is left, not kept with no form on it. A platform operator may deploy the
    # application, so the tab stays with its service entries (D-188), and no secret default.
    assert_patch(
      view,
      ~p"/applications/office/previews?#{[template: "sandbox"]}"
    )

    refute has_element?(view, "#default-form")
    refute has_element?(view, "#template-defaults")
    refute render(view) =~ @value
  end

  test "a secret refused to someone who can no longer see the environment says so", c do
    {:ok, view, _html} =
      live(
        log_in_person(c.conn, c.administrator),
        ~p"/applications/office/secrets?#{[environment: "staging", set: "secret"]}"
      )

    Ehos.Repo.delete_all(Ehos.Authority.RoleBinding)

    view
    |> form("#secret-form", secret: %{name: "DATABASE_URL", value: @value})
    |> render_submit()

    assert {"/applications/office", flash} = assert_redirect(view)
    assert flash["error"] =~ "can no longer see"
    refute inspect(flash) =~ @value
  end

  # #2386: the form's address, for someone it is not offered to, is the tab's on the same template.
  test "the form's address keeps its template for someone it is not offered to", c do
    {:ok, sandbox} =
      Templates.create(Scope.for_person(c.administrator), %{"name" => "sandbox"})

    made_from(sandbox, c.application)
    review = "review-#{System.unique_integer([:positive])}"
    {:ok, _review} = Templates.create(Scope.for_person(c.administrator), %{"name" => review})

    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator", {:application, c.application.id})

    tab = ~p"/applications/office/previews?#{[template: review]}"

    assert {:error, {:live_redirect, %{to: ^tab}}} =
             live(
               log_in_person(c.conn, operator),
               ~p"/applications/office/previews?#{[template: review, set: "default"]}"
             )
  end

  # #769: whether someone may manage the secrets is read again as the tab opens; one whose right
  # went since the page opened goes to the page's own address.
  test "the template defaults go from the tab of someone whose right to them went meanwhile", c do
    {:ok, _template} =
      Templates.create(Scope.for_person(c.administrator), %{"name" => "sandbox"})

    manager = person_fixture()

    binding =
      bind_role(manager, "ehos.application_administrator", {:application, c.application.id})

    bind_role(manager, "ehos.platform_operator", {:application, c.application.id})

    conn = log_in_person(c.conn, manager)
    {:ok, view, _html} = live(conn, ~p"/applications/office")
    assert has_element?(view, "#object-tab-previews")

    Repo.delete!(binding)

    {:ok, view, _html} =
      view
      |> element("#object-tab-previews")
      |> render_click()
      |> follow_redirect(conn, ~p"/applications/office/previews")

    # A platform operator for the application may deploy it, so the tab stays with its service
    # entries (D-188), and no secret default.
    refute has_element?(view, "#template-defaults")
    assert has_element?(view, "#service-entries")
    refute has_element?(view, "#previews-limits-secrets")
    assert has_element?(view, "#previews-limits-services")
  end

  test "someone who may not manage the application's secrets sees no template defaults", c do
    {:ok, _template} =
      Templates.create(Scope.for_person(c.administrator), %{"name" => "sandbox"})

    operator = person_fixture()
    bind_role(operator, "ehos.platform_operator")

    {:ok, view, _html} = live(log_in_person(c.conn, operator), ~p"/applications/office")
    refute has_element?(view, "#template-defaults")
  end

  # An ephemeral environment of `application` made from `template`, by a name no other test uses.
  defp made_from(template, application) do
    %{name: "#{application.name}-pr-#{System.unique_integer([:positive])}", type: "ephemeral"}
    |> environment_fixture()
    |> Ecto.Changeset.change(
      template_id: template.id,
      application_id: application.id,
      expires_at: DateTime.add(DateTime.utc_now(:second), 1, :day)
    )
    |> Repo.update!()
  end

  # The store's login exits, as a call past its time does.
  defp mock_session_exiting,
    do: Hammox.stub(Ehos.Cluster.SecretStoreMock, :session, fn -> exit(:timeout) end)

  # While the value is written, the person's role is taken away.
  defp mock_write_taking_the_role do
    Hammox.stub(Ehos.Cluster.SecretStoreMock, :write, fn _session, _path, _value ->
      Ehos.Repo.delete_all(Ehos.Authority.RoleBinding)
      {:ok, 1}
    end)
  end

  defp mock_delete_environment(name),
    do: Hammox.stub(Ehos.Environments.ClusterMock, :delete_environment, fn ^name -> :ok end)
end
