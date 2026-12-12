defmodule EhosWeb.GitHubLinkController do
  @moduledoc """
  The console's way to GitHub and back when a person links a GitHub account by signing in with
  GitHub (D-222), through `Ehos.DeploymentIdentities.GitHubAccounts`:

  - `POST /github-accounts/link`, the form of `EhosWeb.GitHubAccountsLive`, asks for a sign-in
    within the last ten minutes, starts an attempt, or takes the one `ehosctl` started
    (`attempt`), keeps the PKCE verifier in the signed session cookie, and sends the browser on to
    GitHub with a page of its own, since the console's `form-action 'self'` refuses a redirect
    to another origin after a form;
  - `GET /github-accounts/callback`, GitHub's redirect, finishes the attempt with that verifier and
    the browser's console session, and says the outcome on the GitHub accounts page.

  The callback always sends the browser to the same page, or to sign in when it has no console
  session: nothing in GitHub's query decides where it goes. It reads `code`, `state` and `error`,
  and accepts GitHub's `iss`, which it does not need.
  """

  use EhosWeb, :controller

  alias Ehos.DeploymentIdentities.GitHubAccounts
  alias EhosWeb.GitHubAccountsLive

  # Signed with the session cookie, not encrypted: the verifier is of no use without the state
  # GitHub sends back and the browser's console session.
  @verifier :github_link_verifier
  # As the password sign-in counts one client: a few attempts, and no loop on the callback.
  @callbacks_a_minute 60
  @window_ms 60_000

  @doc "`POST /github-accounts/link`: sends the browser to GitHub to link a GitHub account."
  @spec link(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def link(conn, params) do
    attempt = attempt(params)

    case started(conn, attempt) do
      {:ok, %{redirect: redirect}} ->
        # A page that goes on to GitHub by itself: the console's `form-action 'self'` refuses a
        # redirect to another origin after a form. Kept by no cache, since its address holds the
        # state.
        conn
        |> put_session(@verifier, redirect.verifier)
        |> put_resp_header("cache-control", "no-store")
        |> render(:continue, address: redirect.url)

      {:error, :sign_in_again} ->
        conn
        |> put_session(:person_return_to, page(attempt))
        |> put_flash(:error, "Sign in again to link a GitHub account.")
        |> redirect(to: ~p"/people/reauthenticate")

      {:error, reason} ->
        conn
        |> put_flash(:error, GitHubAccountsLive.link_refusal(reason))
        |> redirect(to: ~p"/github-accounts")
    end
  end

  @doc "`GET /github-accounts/callback`: GitHub's redirect, once the person answered there."
  @spec callback(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def callback(conn, params) do
    case within_bound(conn) do
      :ok -> finished(conn, params)
      {:deny, retry_after_ms} -> too_many(conn, retry_after_ms)
    end
  end

  defp started(conn, nil),
    do: GitHubAccounts.start(conn.assigns.current_scope, session: session(conn))

  defp started(conn, attempt),
    do: GitHubAccounts.take(conn.assigns.current_scope, attempt, session(conn))

  defp finished(conn, params) do
    verifier = get_session(conn, @verifier)
    conn = delete_session(conn, @verifier)

    case GitHubAccounts.finish(params["state"], answer(params), verifier, session(conn)) do
      {:ok, %{account: account, grant_left: grant_left}} ->
        message = "You linked the GitHub account #{account.login}."
        told(conn, :info, message, grant_left, ~p"/github-accounts")

      {:error, :not_signed_in, grant_left} ->
        conn
        |> put_session(:person_return_to, ~p"/github-accounts")
        |> told(
          :error,
          "Sign in, then link your GitHub account again.",
          grant_left,
          ~p"/people/log-in"
        )

      {:error, reason, grant_left} ->
        told(
          conn,
          :error,
          GitHubAccountsLive.link_refusal(reason),
          grant_left,
          ~p"/github-accounts"
        )
    end
  end

  # The advice to revoke the app on GitHub is said here, so the page does not say it again: the
  # notices of the person's attempts are marked seen.
  defp told(conn, kind, message, true, to) do
    _seen = GitHubAccounts.notices(conn.assigns.current_scope)

    conn
    |> put_flash(kind, message <> " " <> GitHubAccountsLive.revoke_advice())
    |> redirect(to: to)
  end

  defp told(conn, kind, message, false, to),
    do: conn |> put_flash(kind, message) |> redirect(to: to)

  defp answer(%{"code" => code}) when is_binary(code), do: {:code, code}
  defp answer(params), do: {:error, params["error"]}

  # Anything but an attempt's id is no attempt, and is kept nowhere: the session cookie has 4 KB.
  defp attempt(%{"attempt" => attempt}) when is_binary(attempt) do
    case Ecto.UUID.cast(attempt) do
      {:ok, id} -> id
      :error -> nil
    end
  end

  defp attempt(_params), do: nil

  defp page(nil), do: ~p"/github-accounts"
  defp page(attempt), do: ~p"/github-accounts?attempt=#{attempt}"

  defp session(conn), do: get_session(conn, :person_token)

  # Counted by the client's address where the console knows it, as `EhosWeb.TLSTransport` counts
  # its connections; behind a proxy that ends TLS, every request is the proxy's, and none is.
  defp within_bound(conn),
    do: within_bound(conn, EhosWeb.Settings.current().client_addresses?())

  defp within_bound(_conn, false), do: :ok

  defp within_bound(conn, true) do
    key = "github_link_callback:" <> EhosWeb.TLSTransport.client_address(conn.remote_ip)

    case Ehos.RateLimit.current().hit(key, @window_ms, @callbacks_a_minute, 1) do
      {:allow, _count} -> :ok
      {:deny, retry_after_ms} -> {:deny, retry_after_ms}
    end
  end

  defp too_many(conn, retry_after_ms) do
    conn
    |> put_resp_header("retry-after", Integer.to_string(div(retry_after_ms, 1000) + 1))
    |> put_status(:too_many_requests)
    |> text("Too many answers from GitHub reached EHOS from your network. Try again in 1 minute.")
  end
end
