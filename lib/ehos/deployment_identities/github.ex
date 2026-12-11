defmodule Ehos.DeploymentIdentities.GitHub do
  @moduledoc """
  What EHOS asks GitHub when a person signs in with GitHub to link their account (D-222): it
  exchanges the code GitHub's redirect carried for a user access token, reads who signed in, and
  revokes the whole grant, so it keeps no token and GitHub asks again the next time.

  A way out (D-160): the tests of linking say what GitHub answers through
  `Ehos.DeploymentIdentities.GitHubMock`. The implementation is
  `Ehos.DeploymentIdentities.GitHubImpl`, chosen at compile time with
  `config :ehos, Ehos.DeploymentIdentities.GitHub, impl: …`.

  Each call takes `opts` with `connect_options: [proxy: …]`, the egress proxy (D-125), as
  `Ehos.EgressProxy.request_options/1` gives them. An answer outside the bounds, or naming no valid
  GitHub user, is `:github_unavailable`.
  """

  alias Ehos.DeploymentIdentities.{GitHubAccessToken, GitHubApp}

  @typedoc "Who signed in: GitHub's numeric id, which a login change keeps, and the login."
  @type user :: %{id: pos_integer(), login: String.t()}

  @doc """
  Exchanges `code`, with the PKCE `verifier` and the `redirect_uri` it was issued for, for a user
  access token of `app`. `:code_refused` when GitHub refuses the code (a code used, expired or
  given with another verifier) or the person's account; any other refusal, of the app's
  credentials or callback, is `:github_unavailable`, and is logged.
  """
  @callback exchange_code(
              code :: String.t(),
              verifier :: String.t(),
              redirect_uri :: String.t(),
              app :: GitHubApp.t(),
              opts :: keyword()
            ) :: {:ok, GitHubAccessToken.t()} | {:error, :code_refused | :github_unavailable}

  @doc "The GitHub user `token` was given to, from `GET /user`."
  @callback user(token :: GitHubAccessToken.t(), opts :: keyword()) ::
              {:ok, user()} | {:error, :github_unavailable}

  @doc """
  Revokes `app`'s whole grant that `token` came with: the access token, and the refresh token
  GitHub gave with it.
  """
  @callback revoke_grant(token :: GitHubAccessToken.t(), app :: GitHubApp.t(), opts :: keyword()) ::
              :ok | {:error, :github_unavailable}

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.DeploymentIdentities.GitHubImpl do
  @moduledoc """
  Asks GitHub over HTTPS with TLS verified: no redirect, no retry, five seconds to connect and for
  each wait, ten seconds in all, and a body of at most 64 KiB (D-222). The token endpoint is on
  `github.com`, the user and the grant on `api.github.com`, as step 1 of D-222's plan found them.

  Each call takes, beside the proxy, Req.Test's `plug:` and a shorter `deadline_ms:` for its own
  test, and nothing that lifts a bound.
  """

  @behaviour Ehos.DeploymentIdentities.GitHub

  require Logger

  alias Ehos.DeploymentIdentities.{GitHubAccessToken, GitHubApp}

  @token_url "https://github.com/login/oauth/access_token"
  @user_url "https://api.github.com/user"
  @api_version "2022-11-28"
  @max_body_bytes 65_536
  @timeout_ms 5_000
  @deadline_ms 10_000
  # PostgreSQL's bigint, where a link keeps the id.
  @max_id 9_223_372_036_854_775_807
  # GitHub's sign-up refuses a hyphen at the end or two together, but older logins hold them, and
  # the id, not the login, is the account.
  @login ~r/\A[A-Za-z0-9][A-Za-z0-9-]{0,38}\z/
  # What GitHub answers about the person's code or account, as its documentation lists them; any
  # other error it gives the token request is taken for the app's (a client secret, a callback).
  @code_errors ["bad_verification_code", "unverified_user_email"]
  @error_word ~r/\A[a-z_]{1,64}\z/
  @token ~r/\A[\x21-\x7e]{1,1024}\z/

  @impl true
  def exchange_code(code, verifier, redirect_uri, %GitHubApp{} = app, opts) do
    form = [
      client_id: app.client_id,
      client_secret: app.client_secret,
      code: code,
      code_verifier: verifier,
      redirect_uri: redirect_uri
    ]

    case call([method: :post, url: @token_url, form: form], opts) do
      {:ok, 200, %{"access_token" => token}} when is_binary(token) -> access_token(token)
      {:ok, 200, %{"error" => error}} when error in @code_errors -> {:error, :code_refused}
      {:ok, 200, %{"error" => error}} -> app_refused(error)
      _otherwise -> {:error, :github_unavailable}
    end
  end

  @impl true
  def user(%GitHubAccessToken{value: token}, opts) do
    request = [method: :get, url: @user_url, auth: {:bearer, token}, headers: api_headers()]

    case call(request, opts) do
      {:ok, 200, %{"id" => id, "login" => login}} -> signed_in(id, login)
      _otherwise -> {:error, :github_unavailable}
    end
  end

  @impl true
  def revoke_grant(%GitHubAccessToken{value: token}, %GitHubApp{} = app, opts) do
    request = [
      method: :delete,
      url: "https://api.github.com/applications/#{URI.encode(app.client_id)}/grant",
      auth: {:basic, app.client_id <> ":" <> app.client_secret},
      headers: api_headers(),
      json: %{access_token: token}
    ]

    case call(request, opts) do
      {:ok, 204, _body} -> :ok
      _otherwise -> {:error, :github_unavailable}
    end
  end

  # A wrong client secret or callback refuses every person's code alike, so it is said to the
  # operator; GitHub's error is a word, and anything else is not repeated.
  defp app_refused(error) do
    Logger.warning("GitHub refused the GitHub App's request for a token: #{error_word(error)}")
    {:error, :github_unavailable}
  end

  defp error_word(error) when is_binary(error),
    do: if(Regex.match?(@error_word, error), do: error, else: "unknown")

  defp error_word(_error), do: "unknown"

  defp access_token(token) do
    if Regex.match?(@token, token),
      do: {:ok, %GitHubAccessToken{value: token}},
      else: {:error, :github_unavailable}
  end

  defp signed_in(id, login)
       when is_integer(id) and id > 0 and id <= @max_id and is_binary(login) do
    if Regex.match?(@login, login),
      do: {:ok, %{id: id, login: login}},
      else: {:error, :github_unavailable}
  end

  defp signed_in(_id, _login), do: {:error, :github_unavailable}

  defp api_headers,
    do: [accept: "application/vnd.github+json", x_github_api_version: @api_version]

  # `receive_timeout` bounds each wait for data, not the read: an answer that sends a byte every
  # few seconds would hold the call for hours. So the whole call has a deadline of its own.
  defp call(request, opts) do
    opts = Keyword.validate!(opts, [:plug, :connect_options, :deadline_ms])
    deadline_ms = min(Keyword.get(opts, :deadline_ms, @deadline_ms), @deadline_ms)
    task = Task.async(fn -> call_once(request, opts) end)

    case Task.yield(task, deadline_ms) || Task.shutdown(task, :brutal_kill) do
      {:ok, result} -> result
      _late -> :unavailable
    end
  end

  defp call_once(request, opts) do
    proxy = opts |> Keyword.get(:connect_options, []) |> Keyword.take([:proxy])
    plug = if opts[:plug], do: [plug: opts[:plug]], else: []
    headers = Keyword.get(request, :headers, accept: "application/json")

    # The caller's options first, the bounds after them, so none is lifted.
    options =
      plug ++
        Keyword.delete(request, :headers) ++
        [
          headers: headers,
          redirect: false,
          retry: false,
          receive_timeout: @timeout_ms,
          connect_options: proxy ++ [timeout: @timeout_ms],
          decode_body: false,
          into: &bounded/2
        ]

    case Req.request(options) do
      {:ok, %Req.Response{status: status, body: body}} when is_binary(body) ->
        {:ok, status, decoded(body)}

      _too_large_or_unreachable ->
        :unavailable
    end
  end

  defp decoded(""), do: nil

  defp decoded(body) do
    case Jason.decode(body) do
      {:ok, decoded} -> decoded
      {:error, _not_json} -> nil
    end
  end

  # The body, kept only while it fits; a larger one ends the call.
  defp bounded({:data, data}, {request, response}) do
    body = if is_binary(response.body), do: response.body, else: ""

    if byte_size(body) + byte_size(data) > @max_body_bytes,
      do: {:halt, {request, %{response | body: :too_large}}},
      else: {:cont, {request, %{response | body: body <> data}}}
  end
end
