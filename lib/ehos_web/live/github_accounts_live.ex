defmodule EhosWeb.GitHubAccountsLive do
  @moduledoc """
  Links, lists and removes the GitHub accounts linked to a person (D-110, D-222), at
  `/github-accounts`, in the frame of their account, as the row GitHub of Account › Profile
  (D-223): the runs an account starts in a trusted
  repository are attributed to its person, and four eyes keeps them from approving what those runs
  put on trial.

  It needs no capability beyond the console's: a person sees, links and removes their own. A
  person links an account by signing in with GitHub: the page names who is signed in, and its form
  goes to `EhosWeb.GitHubLinkController`, which asks for a recent sign-in and sends the browser to
  GitHub. `?attempt=<id>` is the page `ehosctl github link` opens: it offers to continue that
  attempt, or, when it is another person's, refuses and ends it. How an attempt ended, and the
  advice to revoke the GitHub App on GitHub, are read only once the page is connected, as reading
  them marks the advice seen. Each action goes through `Ehos.DeploymentIdentities.GitHubAccounts`,
  which checks and records it, as the API does.
  """

  use EhosWeb, :live_view

  import EhosWeb.AccountComponents

  alias Ehos.DeploymentIdentities.GitHubAccounts

  on_mount {EhosWeb.ObjectHooks, :account}

  @page 50

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.account_frame object={@object} email={@current_scope.person.email} active="profile" />

      <.section id="link-github-account" title="GitHub accounts">
        <:description>
          A run of GitHub Actions in a trusted repository deploys a candidate for a person. EHOS
          finds that person from the GitHub account that started the run. If four eyes is on, that
          person cannot approve the promotion of the candidate.
          <.docs_link path="architecture/operation/deployment-identity.md">
            A deployment's own identity
          </.docs_link>
        </:description>

        <p :if={not @app?} id="no-github-app" class="text-sm">
          {link_refusal(:no_github_app)}
        </p>

        <div :if={@app?} class="space-y-3 text-sm">
          <p>
            You are signed in as <strong>{@current_scope.person.email}</strong>. EHOS links the
            GitHub account that you sign in to on GitHub to you. GitHub asks you to authorize the
            GitHub App of this installation. The app gets no access to your repositories.
          </p>

          <p :if={@taking} id="attempt">
            You started this link with ehosctl. Select <strong>Link a GitHub account</strong>
            to sign in with GitHub. ehosctl then shows the result.
          </p>

          <.form
            for={@form}
            id="link-form"
            action={~p"/github-accounts/link"}
            method="post"
          >
            <input :if={@taking} type="hidden" name="attempt" value={@taking} />
            <.button id="link-button" variant="primary">Link a GitHub account</.button>
          </.form>
        </div>

        <.attempt_outcome attempt={@attempt} />

        <ul :if={@notices != []} id="notices" class="space-y-1 text-sm">
          <li :for={notice <- @notices} id={"notice-#{notice.id}"}>
            {notice_sentence(notice)} {revoke_advice()}
          </li>
        </ul>
      </.section>

      <.section id="my-github-accounts" title="Yours">
        <:description>
          The GitHub accounts that are linked to you. Their runs in a trusted repository deploy on
          your behalf. An account stays linked to you until you or a people manager removes it.
        </:description>
        <.table id="mine" rows={@streams.mine}>
          <:col :let={{_id, account}} label="Account">
            <span class="font-mono">{account.login}</span>
            <span class="text-fg-tertiary">({account.github_id})</span>
          </:col>
          <:col :let={{_id, account}} label="Linked">
            {Calendar.strftime(account.linked_at, "%Y-%m-%d %H:%M UTC")}
          </:col>
          <:col :let={{_id, account}} label="Proof">
            <.badge kind={:accent}>{proof(account.proof)}</.badge>
          </:col>
          <:col :let={{_id, account}} label="">
            <.button
              id={"remove-#{account.id}"}
              variant="danger"
              phx-click="remove"
              phx-value-id={account.id}
              data-confirm={"Remove the GitHub account #{account.login}? EHOS then refuses its runs until you link it again."}
            >
              Remove GitHub account
            </.button>
          </:col>
          <:empty>
            <span id="no-accounts">
              No GitHub accounts. An account shows here when you link it to you.
            </span>
          </:empty>
        </.table>
        <.button :if={@before} id="older" phx-click="older">Show older GitHub accounts</.button>
      </.section>
    </Layouts.app>
    """
  end

  attr :attempt, :any, required: true

  defp attempt_outcome(%{attempt: %{outcome: :linked}} = assigns) do
    ~H"""
    <p id="attempt-linked" class="text-sm">
      The link that you started with ehosctl is done: EHOS linked your GitHub account.
      <span :if={@attempt.revoke_failed} id="attempt-advice">{revoke_advice()}</span>
    </p>
    """
  end

  defp attempt_outcome(%{attempt: %{refused: reason}} = assigns) do
    assigns = assign(assigns, :reason, reason)

    ~H"""
    <p id="attempt-refused" class="text-sm">{link_refusal(@reason)}</p>
    """
  end

  defp attempt_outcome(%{attempt: %{outcome: outcome}} = assigns) when outcome != :waiting do
    ~H"""
    <p id="attempt-refused" class="text-sm">
      {link_refusal(@attempt.outcome)}
      <span :if={@attempt.revoke_failed} id="attempt-advice">{revoke_advice()}</span>
    </p>
    """
  end

  defp attempt_outcome(assigns), do: ~H""

  @impl true
  def mount(params, session, socket) do
    scope = socket.assigns.current_scope
    connected? = connected?(socket)

    # Read once connected: reading the outcome marks its advice seen, and the static render would
    # mark it before the person sees it. The attempt first, so its notice is not listed twice.
    # The form works before the page connects, so the static render already takes the attempt.
    requested = attempt_id(params)
    attempt = if connected?, do: attempt(scope, requested, session["person_token"])
    notices = if connected?, do: GitHubAccounts.notices(scope), else: []

    {:ok,
     socket
     |> assign(page_title: "GitHub accounts")
     |> assign(app?: GitHubAccounts.app?(), attempt: attempt, notices: notices)
     |> assign(taking: taking(requested, attempt))
     |> assign(form: to_form(%{}), before: nil)
     |> stream(:mine, [], reset: true)
     |> page(nil)}
  end

  @impl true
  def handle_event("older", _params, socket), do: {:noreply, page(socket, socket.assigns.before)}

  def handle_event("remove", params, socket) do
    case GitHubAccounts.remove(socket.assigns.current_scope, params["id"]) do
      {:ok, account} ->
        {:noreply,
         socket
         |> put_flash(:info, "You removed the GitHub account #{account.login}.")
         |> reload()}

      {:error, reason} ->
        {:noreply, socket |> put_flash(:error, refusal(reason)) |> reload()}
    end
  end

  # The attempt `ehosctl` started, as its person reads it; another person's is taken by nobody:
  # `take/3` refuses it as `not_yours`, records it and ends it, so `ehosctl` stops at once.
  defp attempt(_scope, nil, _session), do: nil

  defp attempt(scope, id, session) do
    case GitHubAccounts.attempt(scope, id) do
      {:ok, attempt} -> attempt
      {:error, :not_found} -> refused_take(scope, id, session)
    end
  end

  defp refused_take(scope, id, session) do
    {:error, reason} = GitHubAccounts.take(scope, id, session)
    %{refused: reason}
  end

  # The attempt the form takes: the one asked for while it is unread (the static render), or
  # while it waits.
  defp taking(id, nil), do: id
  defp taking(id, %{outcome: :waiting}), do: id
  defp taking(_id, _attempt), do: nil

  defp reload(socket),
    do: socket |> assign(:before, nil) |> stream(:mine, [], reset: true) |> page(nil)

  # A page, and where the next one starts: none after a page shorter than a full one.
  defp page(socket, before) do
    accounts =
      GitHubAccounts.mine(socket.assigns.current_scope, limit: @page, before: before)

    next =
      case List.last(accounts) do
        %{linked_at: linked_at, id: id} when length(accounts) == @page -> {linked_at, id}
        _last -> nil
      end

    socket |> stream(:mine, accounts) |> assign(:before, next)
  end

  defp proof(:github_sign_in), do: "signed in with GitHub"
  defp proof(:run_claim), do: "claimed"

  defp notice_sentence(%{outcome: :linked}), do: "EHOS linked your GitHub account."
  defp notice_sentence(_notice), do: "EHOS did not link your GitHub account."

  @doc """
  The id of the attempt that `params` name as `attempt`, or `nil` for anything but an attempt's id
  as text: nothing is taken, refused, recorded or kept in the session for it. The page's, and the
  form's (`EhosWeb.GitHubLinkController`).
  """
  @spec attempt_id(map()) :: Ecto.UUID.t() | nil
  # Only the 36 characters of the text form: `Ecto.UUID.cast/1` also takes 16 raw bytes.
  def attempt_id(%{"attempt" => id}) when is_binary(id) and byte_size(id) == 36 do
    case Ecto.UUID.cast(id) do
      {:ok, id} -> id
      :error -> nil
    end
  end

  def attempt_id(_params), do: nil

  @doc """
  The sentence for a refusal of `reason` when a person removes a GitHub account: the page's, and
  EHOS's API's (`EhosWeb.GitHubAccountController`).
  """
  @spec refusal(:forbidden | :not_found) :: String.t()
  def refusal(:forbidden),
    do:
      "You cannot remove this GitHub account. A person can remove their own account. " <>
        "For any other, ask a person who manages role bindings for a role that grants " <>
        "ehos.people.manage."

  def refusal(:not_found),
    do: "EHOS does not find this GitHub account. Somebody removed it. Reload the page."

  @doc """
  The sentence for a refusal of `reason` when a person links a GitHub account (D-222): the page's,
  the callback's (`EhosWeb.GitHubLinkController`) and EHOS's API's, as `docs/refusals.md` says
  them.
  """
  @spec link_refusal(atom()) :: String.t()
  def link_refusal(:not_yours),
    do:
      "EHOS did not link a GitHub account. This link does not belong to your sign-in in this " <>
        "browser, or it ended. Start a new link."

  def link_refusal(:already_linked),
    do:
      "EHOS did not link the GitHub account. It is linked to another person. Ask that person " <>
        "or a people manager to remove it."

  def link_refusal(:not_permitted),
    do:
      "EHOS did not link a GitHub account. Your account is disabled, or it no longer opens the " <>
        "console. Ask a person who manages people."

  def link_refusal(:denied),
    do:
      "EHOS did not link a GitHub account. You did not authorize the GitHub App on GitHub. " <>
        "Start a new link, and select Authorize on GitHub."

  def link_refusal(:github_unavailable),
    do:
      "EHOS did not link a GitHub account. GitHub did not answer in time, or did not name a " <>
        "GitHub user. Try again later."

  def link_refusal(:no_github_app),
    do:
      "This installation has no GitHub App, so no one can link a GitHub account. Ask the " <>
        "installation administrator to run ehosctl upgrade --github-app."

  def link_refusal(:too_many_attempts),
    do: "You started 10 links in the last minute. Try again in 1 minute."

  def link_refusal(:forbidden),
    do:
      "You cannot link a GitHub account. Your account opens its applications, not the console. " <>
        "Ask a person who manages role bindings to bind ehos.member to you."

  @doc """
  The advice when the person's authorization of the GitHub App may still be on GitHub: EHOS holds
  no token, but GitHub may not ask them again until they revoke it.
  """
  @spec revoke_advice() :: String.t()
  def revoke_advice,
    do:
      "GitHub may still hold your authorization of the GitHub App of this installation. " <>
        "Revoke it on GitHub, under Settings, Applications, Authorized GitHub Apps."
end
