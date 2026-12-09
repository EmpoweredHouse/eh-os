defmodule Ehos.Mcp.Governance do
  @moduledoc """
  The `mcp` role's two calls to the governance plane's internal listener (D-214), each with a
  person's assistant token as its subject: the person's view of the token's environment, and the
  exchange of the token for a credential to one application there (`EhosWeb.Internal.Router`).
  Each presents the role's projected service-account token, read from its file at each call, since
  the kubelet renews it there, and verifies the listener against the CA the chart names.

  The role holds no key and verifies no token itself: EHOS verifies the assistant token at each
  call, so a view answered means the token is EHOS's, live, and for the environment it names.

  A behaviour, so the role's tests need no governance plane (`Ehos.Mcp.GovernanceMock`); the
  implementation is `Ehos.Mcp.GovernanceImpl`, chosen at compile time with
  `config :ehos, Ehos.Mcp.Governance, impl: …` (D-160). A call is `{:error, :unavailable}` when it
  waits more than 1 second for a connection (`Ehos.Mcp.governance_pool/1`), or more than 10
  seconds for the next part of an answer; an answer larger than the largest view EHOS answers is
  not read, and is `:unavailable`. A view EHOS finds too large is `:view_too_large`.
  """

  alias Ehos.Mcp.Settings

  @typedoc "The person's view: the environment's name, and each application it carries."
  @type view :: %{String.t() => term()}

  @typedoc "A credential to one application, and how many seconds it lives."
  @type credential :: %{token: String.t(), expires_in: pos_integer()}

  @typedoc """
  Why a call is refused: the token is not a live assistant token (`:invalid_grant`), it may not
  reach this environment (`:invalid_target`), the exchange carries nothing (`:refused`), or the
  token is live but its view is larger than EHOS answers (`:view_too_large`).
  """
  @type refusal :: :invalid_grant | :invalid_target | :refused | :unavailable | :view_too_large

  @doc "The person's view of the environment `token`, an assistant token, names."
  @callback view(Settings.t(), token :: String.t()) :: {:ok, view()} | {:error, refusal()}

  @doc "Exchanges `token`, an assistant token, for a credential to the application at `address`."
  @callback exchange(Settings.t(), token :: String.t(), address :: String.t()) ::
              {:ok, credential()} | {:error, refusal()}

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Mcp.GovernanceImpl do
  @moduledoc "`Ehos.Mcp.Governance` over HTTPS with `Req`."

  @behaviour Ehos.Mcp.Governance

  @timeout 10_000
  # A call that finds every connection of the pool busy waits this long, then is :unavailable.
  @pool_timeout 1_000
  # The largest view EHOS answers, and room for the rest of an answer: past this, it is not read.
  @max_body Ehos.SignIn.AssistantExchange.max_view_bytes() + 65_536

  @impl true
  def view(settings, token) do
    case post(settings, "/internal/v1/assistants/view", %{subject_token: token}) do
      {:ok, 200, %{"environment" => environment, "applications" => applications} = view}
      when is_binary(environment) and is_list(applications) ->
        {:ok, view}

      other ->
        refused(other)
    end
  end

  @impl true
  def exchange(settings, token, address) do
    body = %{subject_token: token, resource: address}

    case post(settings, "/internal/v1/assistants/exchange", body) do
      {:ok, 200, %{"access_token" => credential, "expires_in" => seconds}}
      when is_binary(credential) and is_integer(seconds) and seconds > 0 ->
        {:ok, %{token: credential, expires_in: seconds}}

      other ->
        refused(other)
    end
  end

  defp refused({:ok, 400, %{"error" => "invalid_grant"}}), do: {:error, :invalid_grant}
  defp refused({:ok, 400, %{"error" => "invalid_target"}}), do: {:error, :invalid_target}
  defp refused({:ok, 400, %{"error" => "view_too_large"}}), do: {:error, :view_too_large}
  defp refused({:ok, 400, %{"error" => _refused}}), do: {:error, :refused}
  defp refused(_other), do: {:error, :unavailable}

  # The token's path is the chart's mount, from the release's configuration, never a request's.
  # sobelow_skip ["Traversal.FileModule"]
  defp post(settings, path, body) do
    with {:ok, token} <- File.read(settings.token_file),
         {:ok, %Req.Response{status: status, body: answer}} <-
           Req.post(settings.governance <> path,
             json: body,
             auth: {:bearer, String.trim(token)},
             finch: [name: Ehos.Mcp.GovernancePool, pool_timeout: @pool_timeout],
             receive_timeout: @timeout,
             retry: false,
             decode_body: false,
             into: &bounded/2
           ),
         {:ok, answer} <- decoded(answer) do
      {:ok, status, answer}
    end
  rescue
    # Finch raises, rather than answers, when no connection of the pool frees up in time.
    _no_connection in RuntimeError -> {:error, :unavailable}
  end

  # Stops reading past the bound, so a view cannot fill the role's memory.
  defp bounded({:data, data}, {request, response}) do
    body = response.body <> data

    if byte_size(body) > @max_body,
      do: {:halt, {request, %{response | body: :unread}}},
      else: {:cont, {request, %{response | body: body}}}
  end

  defp decoded(:unread), do: {:error, :unavailable}
  defp decoded(body), do: Jason.decode(body)
end
