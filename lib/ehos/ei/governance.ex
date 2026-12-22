defmodule Ehos.Ei.Governance do
  @moduledoc """
  The `ei` role's calls to the governance plane's internal listener (D-149), each with a
  recipient's access token as its subject and the fingerprint of the role's pseudonym key: the
  governance plane verifies the token, checks the recipient, its key and the fingerprint, decides
  the read and records it, and answers what the role sends on. The role holds no signing key and
  verifies no token itself.

  Each call presents the role's projected service-account token, read from its file at each call,
  since the kubelet renews it there, and verifies the listener against the CA the chart names.

  A behaviour, so the role's tests need no governance plane (`Ehos.Ei.GovernanceMock`); the
  implementation is `Ehos.Ei.GovernanceImpl`, chosen at compile time with
  `config :ehos, Ehos.Ei.Governance, impl: …` (D-160).
  """

  alias Ehos.Ei.Settings

  @typedoc "The whole catalog, or the export of one application in one environment."
  @type scope :: :all | {environment :: String.t(), application :: String.t()}

  @typedoc "The recipient the governance plane found the token to be."
  @type recipient :: %{id: String.t(), name: String.t(), pseudonym_generation: pos_integer()}

  @typedoc """
  Why a call is refused: the token is not a live access token of a recipient for the role
  (`:invalid_token`), the environment or application is not exported (`:not_exported`), the
  governance plane pinned another pseudonym key (`:pseudonym_key_changed`), the recipient read more
  than it allows (`{:rate_limited, seconds}`), it refused the call's body (`:invalid_request`), or it
  did not answer in time, or answered what the role does not read (`:unavailable`).
  """
  @type refusal ::
          :invalid_token
          | :not_exported
          | :pseudonym_key_changed
          | {:rate_limited, pos_integer()}
          | :invalid_request
          | :unavailable
          | :unknown_item
          | :no_document
          | :rendering

  @doc """
  The catalog, or one application's export, for the recipient `token` names, as the role answers
  it, with the recipient; `fingerprint` is the role's pseudonym key's (`Ehos.Ei.Pseudonyms`).
  """
  @callback catalog(Settings.t(), token :: String.t(), fingerprint :: String.t(), scope()) ::
              {:ok, recipient(), answer :: map()} | {:error, refusal()}

  @doc """
  A page of the domain feed of an application in a production environment, after the item
  `after_item` (nil: from the first), of at most `limit` items, with the recipient. Refused
  `:unknown_item` when the feed does not hold `after_item`.
  """
  @callback feed(
              Settings.t(),
              token :: String.t(),
              fingerprint :: String.t(),
              {environment :: String.t(), application :: String.t()},
              after_item :: String.t() | nil,
              limit :: 1..50
            ) :: {:ok, recipient(), answer :: map()} | {:error, refusal()}

  @doc """
  The whole domain description the newest item of the feed names, with the recipient. Refused
  `:no_document` before the feed has an item, and `:rendering` while it is rendered.
  """
  @callback current(
              Settings.t(),
              token :: String.t(),
              fingerprint :: String.t(),
              {environment :: String.t(), application :: String.t()}
            ) :: {:ok, recipient(), answer :: map()} | {:error, refusal()}

  @impl_module Application.compile_env!(:ehos, [__MODULE__, :impl])

  @doc "The implementation this build was compiled with."
  @spec current() :: module()
  def current, do: @impl_module
end

defmodule Ehos.Ei.GovernanceImpl do
  @moduledoc """
  `Ehos.Ei.Governance` over HTTPS with `Req`, on the pool `Ehos.Ei.governance_pool/1` starts. A
  call is `{:error, :unavailable}` when it waits more than 1 second for a connection, more than 10
  seconds for the next part of an answer, or when the answer is larger than the role answers and
  the envelope around it: it is not read past that bound.
  """

  @behaviour Ehos.Ei.Governance

  @timeout 10_000
  # A call that finds every connection of the pool busy waits this long, then is :unavailable.
  @pool_timeout 1_000
  # The role's answer bound and room for the envelope: past this, the answer is not read.
  @max_body Ehos.Ei.max_answer_bytes() + 65_536

  @impl true
  def catalog(settings, token, fingerprint, scope) do
    body = Map.merge(%{subjectToken: token, keyFingerprint: fingerprint}, scoped(scope))

    case post(settings, "/internal/v1/ei/catalog", body) do
      {:ok, 200, %{"recipient" => recipient, "answer" => %{} = answer}} ->
        with_recipient(recipient, answer)

      other ->
        refused(other)
    end
  end

  @impl true
  def feed(settings, token, fingerprint, {environment, application}, after_item, limit) do
    settings
    |> post("/internal/v1/ei/feed", %{
      subjectToken: token,
      keyFingerprint: fingerprint,
      environment: environment,
      application: application,
      after: after_item,
      limit: limit
    })
    |> answered()
  end

  @impl true
  def current(settings, token, fingerprint, {environment, application}) do
    settings
    |> post("/internal/v1/ei/current", %{
      subjectToken: token,
      keyFingerprint: fingerprint,
      environment: environment,
      application: application
    })
    |> answered()
  end

  defp answered({:ok, 200, %{"recipient" => recipient, "answer" => %{} = answer}}),
    do: with_recipient(recipient, answer)

  defp answered(other), do: refused(other)

  defp scoped(:all), do: %{}

  defp scoped({environment, application}),
    do: %{environment: environment, application: application}

  defp with_recipient(%{"id" => id, "name" => name, "pseudonymGeneration" => generation}, answer)
       when is_binary(id) and is_binary(name) and is_integer(generation) and generation >= 1,
       do: {:ok, %{id: id, name: name, pseudonym_generation: generation}, answer}

  defp with_recipient(_recipient, _answer), do: {:error, :unavailable}

  defp refused({:ok, 400, %{"error" => "invalid_request"}}), do: {:error, :invalid_request}
  defp refused({:ok, 401, %{"error" => "invalid_token"}}), do: {:error, :invalid_token}
  defp refused({:ok, 404, %{"error" => "not_exported"}}), do: {:error, :not_exported}

  defp refused({:ok, 409, %{"error" => "unknown_item"}}), do: {:error, :unknown_item}
  defp refused({:ok, 404, %{"error" => "no_document"}}), do: {:error, :no_document}
  defp refused({:ok, 503, %{"error" => "rendering"}}), do: {:error, :rendering}

  defp refused({:ok, 409, %{"error" => "pseudonym_key_changed"}}),
    do: {:error, :pseudonym_key_changed}

  defp refused({:ok, 429, %{"error" => "rate_limited"} = refusal}),
    do: {:error, {:rate_limited, retry_after(refusal["retryAfter"])}}

  defp refused(_other), do: {:error, :unavailable}

  defp retry_after(seconds) when is_integer(seconds) and seconds >= 1, do: seconds
  defp retry_after(_none), do: 1

  # The token's path is the chart's mount, from the release's configuration, never a request's.
  # sobelow_skip ["Traversal.FileModule"]
  defp post(settings, path, body) do
    with {:ok, token} <- File.read(settings.token_file),
         {:ok, %Req.Response{status: status, body: answer}} <-
           Req.post(settings.governance <> path,
             json: body,
             auth: {:bearer, String.trim(token)},
             finch: [name: Ehos.Ei.GovernancePool, pool_timeout: @pool_timeout],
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

  # Stops reading past the bound, so an answer cannot fill the role's memory.
  defp bounded({:data, data}, {request, response}) do
    body = response.body <> data

    if byte_size(body) > @max_body,
      do: {:halt, {request, %{response | body: :unread}}},
      else: {:cont, {request, %{response | body: body}}}
  end

  defp decoded(:unread), do: {:error, :unavailable}
  defp decoded(body), do: Jason.decode(body)
end
