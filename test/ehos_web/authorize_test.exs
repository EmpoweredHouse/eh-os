defmodule EhosWeb.AuthorizeTest do
  # A refused page leaves a row in the audit record, so the tests need the database.
  use Ehos.DataCase, async: true

  @moduletag evidence: "D-31"

  # The pages that need no capability: signing in, with a second factor too (D-257), setting a
  # forgotten password (D-163), a person's own account and their sign-ins, the console's settings
  # in their browser, roles, credentials, activity (D-82), GitHub accounts (D-110) and data
  # sessions (D-116), their AI assistants (#2195), their second factors (D-257), and checking an ehos.yaml, which decides
  # nothing (D-51).
  @no_capability [
    EhosWeb.PersonLive.Login,
    EhosWeb.PersonLive.Confirmation,
    EhosWeb.PersonLive.SecondFactor,
    EhosWeb.PersonLive.ForgotPassword,
    EhosWeb.PersonLive.Settings,
    EhosWeb.PersonLive.Settings.SecondFactors,
    EhosWeb.MySignInsLive,
    EhosWeb.SystemSettingsLive,
    EhosWeb.MyRolesLive,
    EhosWeb.MyActivityLive,
    EhosWeb.MyDataSessionsLive,
    EhosWeb.MyAssistantsLive,
    EhosWeb.GitHubAccountsLive,
    EhosWeb.CredentialsLive,
    EhosWeb.EhosYamlLive
  ]

  test "every console page names a capability from the catalogue, in every live_session" do
    pages =
      for %{metadata: %{phoenix_live_view: {view, _action, _opts, _live_session}}} <-
            Phoenix.Router.routes(EhosWeb.Router),
          view not in @no_capability,
          uniq: true,
          do: view

    assert pages != []

    for view <- pages do
      Code.ensure_loaded!(view)

      assert function_exported?(view, :__capability__, 0),
             "#{inspect(view)} names no capability: add `use EhosWeb.Authorize, \"ehos...\"`"

      for capability <- List.wrap(view.__capability__()),
          do: assert(Ehos.Authority.capability!(capability))
    end
  end

  test "every capability of Stage 4 or earlier is claimed by a console page" do
    claimed =
      for %{metadata: %{phoenix_live_view: {view, _action, _opts, _live_session}}} <-
            Phoenix.Router.routes(EhosWeb.Router),
          view not in @no_capability,
          capability <- List.wrap(view.__capability__()),
          into: MapSet.new(),
          do: capability

    # D-80: the people page claims reading, which managing implies, and acts for a manager.
    claimed =
      if "ehos.people.read" in claimed,
        do: MapSet.put(claimed, "ehos.people.manage"),
        else: claimed

    # A capability of a later stage is claimed by that stage (D-31).
    for %{name: name, stage: stage} <- Ehos.Authority.catalogue(), stage <= 4 do
      assert name in claimed, "#{name} acts from Stage #{stage}, but no page claims it"
    end
  end

  test "a page mounted without a signed-in scope is refused, not crashed" do
    socket = %Phoenix.LiveView.Socket{assigns: %{__changed__: %{}, flash: %{}}}

    assert {:halt, socket} =
             EhosWeb.Authorize.on_mount({"ehos.people.manage", :platform}, %{}, %{}, socket)

    assert socket.redirected == {:redirect, %{to: "/", status: 302}}
    assert socket.assigns.flash["error"] =~ "ehos.people.manage"

    assert [%Ehos.Audit.Event{action: "page.open", outcome: :refused, actor_id: nil} = event] =
             Repo.all(Ehos.Audit.Event)

    assert event.reason == "missing_capability"
    assert event.capability == "ehos.people.manage"
  end

  test "a page that names a capability outside the catalogue does not compile" do
    assert_raise ArgumentError, ~r/"ehos.people.delete" is not in the platform catalogue/, fn ->
      Code.compile_quoted(
        quote do
          defmodule EhosWeb.AuthorizeTest.Unknown do
            use Phoenix.LiveView
            use EhosWeb.Authorize, "ehos.people.delete"
          end
        end
      )
    end
  end
end
