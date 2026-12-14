defmodule EhosWeb.GitHubLinkControllerTest do
  # D-222 (#2349): the console's way to GitHub and back. The form of the GitHub accounts page asks
  # for a recent sign-in and sends the browser to GitHub with the verifier in the session; GitHub's
  # redirect comes back to the callback, which finishes the attempt and always lands on the page.
  # GitHub is Ehos.DeploymentIdentities.GitHubMock, the installation's app GitHubAppMock (D-160).
  use EhosWeb.ConnCase, async: true

  import Ecto.Query
  import Ehos.AccountsFixtures
  import Hammox

  alias Ehos.Accounts.Scope
  alias Ehos.Audit.Event
  alias Ehos.DeploymentIdentities.{GitHubAccessToken, GitHubAccount, GitHubAccounts}
  alias Ehos.DeploymentIdentities.{GitHubApp, GitHubAppMock, GitHubLinkAttempt, GitHubMock}
  alias Ehos.Repo
  alias EhosWeb.GitHubAccountsLive

  @moduletag evidence: "D-222"

  @app %GitHubApp{client_id: "Iv23liTrial0001", client_secret: "the-app-secret-0001"}
  @code "a-code-github-gave"
  @token "ghu_" <> String.duplicate("T0k3n", 7)

  setup :verify_on_exit!

  setup %{conn: conn} do
    ada = person_fixture()
    %{ada: ada, conn: log_in_person(conn, ada)}
  end

  describe "POST /github-accounts/link" do
    # The console's `form-action 'self'` refuses a redirect to another origin after a form, so a
    # page of its own goes on to GitHub, as the sign-in's continue page does.
    test "sends the browser on to GitHub with a challenge, and keeps the verifier in the session",
         c do
      mock_app()

      conn = post(c.conn, ~p"/github-accounts/link")

      assert html_response(conn, 200)
      assert get_resp_header(conn, "cache-control") == ["no-store"]
      url = github_url(conn)
      assert refresh(conn) == "0;url=" <> url
      assert "https://github.com/login/oauth/authorize?" <> query = url
      query = URI.decode_query(query)
      verifier = get_session(conn, :github_link_verifier)

      assert query["client_id"] == @app.client_id
      assert query["redirect_uri"] == Ehos.Console.url() <> "/github-accounts/callback"
      assert query["code_challenge_method"] == "S256"
      assert query["code_challenge"] == challenge(verifier)
      assert [%GitHubLinkAttempt{started_by: :console, outcome: nil}] = attempts(c.ada)
    end

    test "asks for a sign-in again when the last one is older than 10 minutes, and comes back",
         c do
      mock_app()
      conn = log_in_person(build_conn(), c.ada, token_authenticated_at: minutes_ago(11))

      conn = post(conn, ~p"/github-accounts/link")

      assert redirected_to(conn) == ~p"/people/reauthenticate"
      assert get_session(conn, :person_return_to) == ~p"/account/profile/github"
      assert get_session(conn, :github_link_verifier) == nil
      assert attempts(c.ada) == []
    end

    test "without a GitHub App, says who turns it on and sends nobody to GitHub", c do
      stub(GitHubAppMock, :app, fn -> :none end)

      conn = post(c.conn, ~p"/github-accounts/link")

      assert redirected_to(conn) == ~p"/account/profile/github"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "ehosctl upgrade --github-app"
      assert attempts(c.ada) == []
    end

    test "takes an attempt ehosctl started, as the state of this console session", c do
      mock_app()
      {:ok, started} = GitHubAccounts.start(Scope.for_person(c.ada), session: nil)

      conn = post(c.conn, ~p"/github-accounts/link", %{"attempt" => started.id})

      assert "https://github.com/login/oauth/authorize?" <> _query = github_url(conn)
      assert get_session(conn, :github_link_verifier)

      assert [%GitHubLinkAttempt{id: id, started_by: :ehosctl, session_token_hash: hash}] =
               attempts(c.ada)

      assert id == started.id
      assert hash
    end

    test "comes back to the attempt ehosctl started after a sign-in again", c do
      mock_app()
      {:ok, started} = GitHubAccounts.start(Scope.for_person(c.ada), session: nil)
      conn = log_in_person(build_conn(), c.ada, token_authenticated_at: minutes_ago(11))

      conn = post(conn, ~p"/github-accounts/link", %{"attempt" => started.id})

      assert redirected_to(conn) == ~p"/people/reauthenticate"

      assert get_session(conn, :person_return_to) ==
               ~p"/account/profile/github?attempt=#{started.id}"
    end

    test "takes an attempt that is not an id for no attempt, and keeps no such value", c do
      mock_app()
      conn = log_in_person(build_conn(), c.ada, token_authenticated_at: minutes_ago(11))

      conn = post(conn, ~p"/github-accounts/link", %{"attempt" => String.duplicate("a", 5000)})

      assert redirected_to(conn) == ~p"/people/reauthenticate"
      assert get_session(conn, :person_return_to) == ~p"/account/profile/github"
    end

    test "is not reached without a sign-in" do
      conn = post(build_conn(), ~p"/github-accounts/link")

      assert redirected_to(conn) == ~p"/people/log-in"
    end
  end

  describe "GET /github-accounts/callback" do
    test "links the account, removes the verifier and lands on the page", c do
      mock_app()
      conn = post(c.conn, ~p"/github-accounts/link")
      {state, verifier} = {state(conn), get_session(conn, :github_link_verifier)}
      mock_exchange_code(verifier, {:ok, access_token()})
      mock_user({:ok, %{id: 4_242, login: "ada-dev"}})
      mock_revoke_grant(:ok)

      conn =
        conn
        |> recycle()
        |> get(~p"/github-accounts/callback", %{"code" => @code, "state" => state})

      assert redirected_to(conn) == ~p"/account/profile/github"
      assert get_session(conn, :github_link_verifier) == nil

      assert Phoenix.Flash.get(conn.assigns.flash, :info) ==
               "You linked the GitHub account ada-dev."

      assert [%GitHubAccount{login: "ada-dev", github_id: 4_242, proof: :github_sign_in}] =
               GitHubAccounts.mine(Scope.for_person(c.ada))
    end

    @tag :capture_log
    test "accepts GitHub's iss, and lets nothing in the query choose where the browser goes", c do
      mock_app()
      conn = post(c.conn, ~p"/github-accounts/link")
      {state, verifier} = {state(conn), get_session(conn, :github_link_verifier)}
      mock_exchange_code(verifier, {:ok, access_token()})
      mock_user({:ok, %{id: 4_243, login: "ada-dev"}})
      mock_revoke_grant({:error, :github_unavailable})

      conn =
        conn
        |> recycle()
        |> get(~p"/github-accounts/callback", %{
          "code" => @code,
          "state" => state,
          "iss" => "https://github.com/login/oauth",
          "redirect" => "https://elsewhere.example",
          "return_to" => "https://elsewhere.example"
        })

      assert redirected_to(conn) == ~p"/account/profile/github"

      assert Phoenix.Flash.get(conn.assigns.flash, :info) ==
               "You linked the GitHub account ada-dev. " <> GitHubAccountsLive.revoke_advice()

      # The flash showed the advice, so the page does not show it again.
      assert GitHubAccounts.notices(Scope.for_person(c.ada)) == []
    end

    test "says a refusal in words, and the advice when the code left a grant on GitHub", c do
      mock_app()
      notice = notice!(c.ada)
      conn = post(c.conn, ~p"/github-accounts/link")

      conn =
        conn
        |> recycle()
        |> get(~p"/github-accounts/callback", %{"code" => @code, "state" => "not-a-state"})

      assert redirected_to(conn) == ~p"/account/profile/github"

      assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
               GitHubAccountsLive.link_refusal(:not_yours) <>
                 " " <> GitHubAccountsLive.revoke_advice()

      # A callback of no attempt of hers leaves the page her notices.
      assert [%{id: id}] = GitHubAccounts.notices(Scope.for_person(c.ada))
      assert id == notice.id
    end

    test "says the person declined on GitHub", c do
      mock_app()
      conn = post(c.conn, ~p"/github-accounts/link")
      state = state(conn)

      conn =
        conn
        |> recycle()
        |> get(~p"/github-accounts/callback", %{"error" => "access_denied", "state" => state})

      assert Phoenix.Flash.get(conn.assigns.flash, :error) ==
               GitHubAccountsLive.link_refusal(:denied)

      assert [%GitHubLinkAttempt{outcome: :denied}] = attempts(c.ada)
    end

    test "with no console session, ends the state, records nothing and sends the browser to sign in",
         c do
      mock_app()
      conn = post(c.conn, ~p"/github-accounts/link")
      state = state(conn)

      conn =
        build_conn()
        |> get(~p"/github-accounts/callback", %{"code" => @code, "state" => state})

      assert redirected_to(conn) == ~p"/people/log-in"
      assert get_session(conn, :person_return_to) == ~p"/account/profile/github"
      assert [%GitHubLinkAttempt{outcome: :not_yours, revoke_failed: true}] = attempts(c.ada)
      assert refusals(c.ada) == []
    end

    test "refuses past 60 callbacks a minute from one client's address" do
      stub(EhosWeb.SettingsMock, :client_addresses?, fn -> true end)
      address = unique_client()

      for _ <- 1..60 do
        conn = get(%{build_conn() | remote_ip: address}, ~p"/github-accounts/callback")
        assert redirected_to(conn) == ~p"/people/log-in"
      end

      conn = get(%{build_conn() | remote_ip: address}, ~p"/github-accounts/callback")

      assert conn.status == 429
      assert get_resp_header(conn, "retry-after") != []
    end

    # The test logger drops debug lines, where Phoenix prints a request's parameters; this is
    # the filter it prints them through.
    test "keeps the state and the code out of the log" do
      query = %{"code" => @code, "state" => "a-state", "iss" => "https://github.com/login/oauth"}

      assert Phoenix.Logger.filter_values(query) == %{
               "code" => "[FILTERED]",
               "state" => "[FILTERED]",
               "iss" => "https://github.com/login/oauth"
             }
    end
  end

  defp state(conn) do
    %URI{query: query} = conn |> github_url() |> URI.parse()
    query |> URI.decode_query() |> Map.fetch!("state")
  end

  defp github_url(conn), do: attribute(conn, "#github-continue-link", "href")
  defp refresh(conn), do: attribute(conn, "meta[http-equiv=refresh]", "content")

  defp attribute(conn, selector, name) do
    [value] =
      conn
      |> html_response(200)
      |> LazyHTML.from_document()
      |> LazyHTML.query(selector)
      |> LazyHTML.attribute(name)

    value
  end

  defp challenge(verifier),
    do: :sha256 |> :crypto.hash(verifier) |> Base.url_encode64(padding: false)

  defp attempts(person),
    do: Repo.all(from a in GitHubLinkAttempt, where: a.person_id == ^person.id)

  defp refusals(person),
    do:
      Repo.all(
        from e in Event,
          where: e.action == "github_account.link" and e.subject_id == ^person.id,
          select: e.reason
      )

  # An ended attempt of `person` whose advice to revoke the GitHub App they have not seen.
  defp notice!(person) do
    Repo.insert!(%GitHubLinkAttempt{
      person_id: person.id,
      state_hash: :crypto.strong_rand_bytes(32),
      started_by: :console,
      outcome: :github_unavailable,
      revoke_failed: true,
      expires_at: DateTime.utc_now(:second)
    })
  end

  defp minutes_ago(minutes), do: DateTime.add(DateTime.utc_now(:second), -minutes * 60)

  # Tests that count clients run at the same time, against one counter: each has an address of its own.
  defp unique_client do
    n = System.unique_integer([:positive])
    {10, rem(div(n, 65_536), 256), rem(div(n, 256), 256), rem(n, 256)}
  end

  defp access_token, do: %GitHubAccessToken{value: @token}

  defp mock_app, do: stub(GitHubAppMock, :app, fn -> @app end)

  defp mock_exchange_code(verifier, result) do
    expect(GitHubMock, :exchange_code, fn @code, ^verifier, _redirect_uri, @app, _opts ->
      result
    end)
  end

  defp mock_user(result),
    do: expect(GitHubMock, :user, fn %GitHubAccessToken{}, _opts -> result end)

  defp mock_revoke_grant(result),
    do: expect(GitHubMock, :revoke_grant, fn %GitHubAccessToken{}, @app, _opts -> result end)
end
