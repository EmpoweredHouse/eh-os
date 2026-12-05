defmodule Ehos.ClusterMcp do
  @moduledoc """
  An AI assistant signed in as `mcp-inspector` and calling EHOS's MCP server, for
  test/cluster/mcp_test.exs (D-214, D-215): the sign-in a browser makes through EHOS's log-in and
  consent pages, with PKCE, to the address the MCP Inspector listens on
  (`Ehos.Dev.McpInspector`), and the calls of the stateless protocol of 2026-07-28 to the `mcp`
  role at `https://mcp.<host>/<environment>`, through the cluster's ingress. The requests are
  Ehos.ClusterBrowser's, by host, with a cookie jar.

  Nothing here prints a link, a cookie, a code, a password or a token: a failure message can reach
  CI's log.
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  import Ehos.ClusterBrowser,
    only: [at: 3, csrf!: 2, failure: 1, location: 2, navigate: 2, post_form: 4, refresh!: 3]

  import ExUnit.Assertions, only: [flunk: 1]

  alias Ehos.ClusterCase
  alias Ehos.Dev.Cluster
  alias Ehos.Dev.McpInspector

  @client "mcp-inspector"
  @protocol "2026-07-28"
  @read "ehos.mcp.read"
  @both "ehos.mcp.read ehos.mcp.write"

  @doc "The MCP server's host at the cluster's ingress."
  @spec host() :: String.t()
  def host, do: "mcp." <> Cluster.host()

  @doc "The address of `environment` on the MCP server (D-215): the audience its tokens name."
  @spec address(String.t()) :: String.t()
  def address(environment), do: "https://#{host()}/#{environment}"

  @doc """
  Signs in as `mcp-inspector` for `environment`, as the person with `email` and `password`, who
  types the password on EHOS's log-in page and allows `allowed` on its consent page: `:read`, or
  `:write` to read and write. Answers the token response, decoded; fails the test at the first
  step that went elsewhere.
  """
  @spec sign_in!(String.t(), String.t(), String.t(), :read | :write) :: map()
  def sign_in!(email, password, environment, allowed \\ :read) do
    ehos = Cluster.host()
    verifier = random(32)
    state = random(12)

    authorize =
      "https://#{ehos}/oauth/authorize?" <> request(verifier, state, environment, allowed)

    {jar, sent} = navigate(%{}, authorize)
    log_in = redirected!(sent, ehos, "/people/log-in", "the sign-in")
    {jar, page} = navigate(jar, log_in)
    if page.status != 200, do: flunk("the log-in page answered #{page.status}")

    {jar, logged_in} =
      post_form(jar, ehos, "/people/log-in", [
        {"_csrf_token", csrf!(page, "the log-in page")},
        {"person[email]", email},
        {"person[password]", password}
      ])

    continue = redirected!(logged_in, ehos, "/oauth/authorize/continue", "the log-in")
    {jar, consent} = continued(jar, continue)
    if consent.status != 200, do: flunk("the consent page answered #{consent.status}")

    {jar, answered} =
      post_form(jar, ehos, "/oauth/authorize/consent", [
        {"_csrf_token", csrf!(consent, "the consent page")},
        {"answer", Atom.to_string(allowed)},
        {"request", consented_request!(consent)}
      ])

    continue = redirected!(answered, ehos, "/oauth/authorize/continue", "the consent")
    {_jar, back} = continued(jar, continue)
    code = returned_code!(back, state)
    exchanged!(code, verifier)
  end

  defp request(verifier, state, environment, allowed) do
    URI.encode_query(%{
      "response_type" => "code",
      "client_id" => @client,
      "redirect_uri" => McpInspector.redirect_uri(),
      "scope" => if(allowed == :write, do: @both, else: @read),
      "state" => state,
      "code_challenge" => Base.url_encode64(:crypto.hash(:sha256, verifier), padding: false),
      "code_challenge_method" => "S256",
      "resource" => address(environment)
    })
  end

  defp random(bytes), do: Base.url_encode64(:crypto.strong_rand_bytes(bytes), padding: false)

  # The continue page sends the browser on to the authorization request, by a meta refresh.
  defp continued(jar, continue) do
    {jar, page} = navigate(jar, continue)
    if page.status != 200, do: flunk("the continue page answered #{page.status}")
    navigate(jar, refresh!(page, Cluster.host(), "the continue page"))
  end

  defp redirected!(response, from, path, what) do
    if response.status not in [302, 303], do: flunk("#{what} answered #{response.status}")
    to = location(response, from)

    if URI.parse(to).host != from or URI.parse(to).path != path,
      do: flunk("#{what} sent the browser elsewhere than #{path}")

    to
  end

  defp consented_request!(page) do
    case Regex.run(~r/name="request" value="([^"]+)"/, page.body, capture: :all_but_first) do
      [request] -> request
      nil -> flunk("the consent page names no request")
    end
  end

  defp returned_code!(back, state) do
    if back.status != 302, do: flunk("the sign-in answered #{back.status}, not the code")
    uri = URI.parse(location(back, Cluster.host()))

    if "#{uri.scheme}://#{uri.host}:#{uri.port}#{uri.path}" != McpInspector.redirect_uri(),
      do: flunk("EHOS returned the sign-in elsewhere than the Inspector's address")

    case URI.decode_query(uri.query || "") do
      %{"code" => code, "state" => ^state} -> code
      %{"error" => error} -> flunk("EHOS returned the sign-in with #{error}")
      _other -> flunk("EHOS returned the sign-in without a code for its state")
    end
  end

  defp exchanged!(code, verifier) do
    body =
      URI.encode_query(%{
        "grant_type" => "authorization_code",
        "client_id" => @client,
        "code" => code,
        "redirect_uri" => McpInspector.redirect_uri(),
        "code_verifier" => verifier
      })

    case at(Cluster.host(), "/oauth/token",
           method: :post,
           headers: [{"content-type", "application/x-www-form-urlencoded"}],
           body: body
         ) do
      {:ok, %Req.Response{status: 200, body: %{"access_token" => _token} = tokens}} -> tokens
      {:ok, %Req.Response{status: status}} -> flunk("the token endpoint answered #{status}")
      {:error, exception} -> flunk("the token endpoint: #{failure(exception)}")
    end
  end

  @doc """
  A JSON-RPC request `method` with `params` to `environment`'s address on the MCP server, as an
  MCP client of the stateless protocol sends it, with `token` and the client's `capabilities`
  (elicitation, for one). Answers the status and the JSON-RPC response, decoded from the one
  event phantom_mcp streams or from a JSON body, or the body as it came for anything else.
  """
  @spec rpc(String.t(), String.t(), String.t(), map(), map()) :: {pos_integer(), term()}
  def rpc(token, environment, method, params, capabilities \\ %{}) do
    meta = %{
      "io.modelcontextprotocol/protocolVersion" => @protocol,
      "io.modelcontextprotocol/clientCapabilities" => capabilities
    }

    name = if method == "tools/call", do: [{"mcp-name", params["name"]}], else: []

    headers =
      [
        {"accept", "application/json, text/event-stream"},
        {"mcp-protocol-version", @protocol},
        {"mcp-method", method},
        {"authorization", "Bearer " <> token}
      ] ++ name

    body = %{
      "jsonrpc" => "2.0",
      "id" => 1,
      "method" => method,
      "params" => Map.put(params, "_meta", meta)
    }

    case at(host(), "/" <> environment, method: :post, json: body, headers: headers) do
      {:ok, %Req.Response{status: status, body: body}} -> {status, decoded(body)}
      {:error, exception} -> flunk("#{host()}: #{failure(exception)}")
    end
  end

  defp decoded("event: message\ndata: " <> data), do: data |> String.trim() |> Jason.decode!()
  defp decoded(body), do: body

  @doc """
  The tool `name` called with `arguments` in `environment`: `{:ok, text}` for its answer, or
  `{:error, text}` for a tool error. Fails the test on any other answer.
  """
  @spec tool(String.t(), String.t(), String.t(), map()) :: {:ok | :error, String.t()}
  def tool(token, environment, name, arguments) do
    params = %{"name" => name, "arguments" => arguments}

    case rpc(token, environment, "tools/call", params) do
      {200, %{"result" => %{"isError" => true, "content" => [%{"text" => text}]}}} ->
        {:error, text}

      {200, %{"result" => %{"content" => [%{"type" => "text", "text" => text}]}}} ->
        {:ok, text}

      {status, _answer} ->
        flunk("#{name} answered #{status} without a tool's result")
    end
  end

  @doc """
  The exchange of `token`, an assistant token, for a credential to the application at `address`,
  made from a pod of the `mcp` role as the role makes it (`Ehos.Mcp.GovernanceImpl`): to the
  internal listener the role's settings name, verified against their CA alone and by its name, with the
  pod's projected service-account token. Answers the status and the decoded body. A test holds the
  credential the role would hold, and sends it where the role would not: the call a compromised
  role, or a crafted request, could make.

  The script it runs in the pod holds `token`, so a failure says kubectl's status and what the pod
  wrote to stderr, never the script.
  """
  @spec role_exchange!(String.t(), String.t()) :: {pos_integer(), map()}
  def role_exchange!(token, address) do
    settings =
      ClusterCase.kubectl_stdout!(
        ["--namespace", ClusterCase.namespace(), "get", "deployment/ehos-mcp", "-o"] ++
          [
            ~S|jsonpath={.spec.template.spec.containers[?(@.name=="mcp")].env[?(@.name=="EHOS_MCP")].value}|
          ]
      )
      |> Jason.decode!()

    %URI{host: governance, port: port} = URI.parse(settings["governance"])
    # A JWT and an https URL hold no quote, so the body goes in single quotes as it is.
    body = Jason.encode!(%{subject_token: token, resource: address})

    # printf turns each \\r\\n into a line end. openssl's stderr holds no part of the request.
    script =
      "t=$(cat #{settings["tokenFile"]}); b='#{body}'; " <>
        "printf 'POST /internal/v1/assistants/exchange HTTP/1.1\\r\\nHost: %s\\r\\n" <>
        "Authorization: Bearer %s\\r\\nContent-Type: application/json\\r\\n" <>
        "Content-Length: %s\\r\\nConnection: close\\r\\n\\r\\n%s' " <>
        ~s|'#{governance}' "$t" "${#b}" "$b" \| timeout 10 openssl s_client -quiet | <>
        "-verify_return_error -verify_hostname #{governance} " <>
        "-CAfile #{settings["governanceCa"]} -no-CApath -no-CAstore " <>
        "-connect #{governance}:#{port} -servername #{governance}"

    args =
      ["--namespace", ClusterCase.namespace(), "exec", "deploy/ehos-mcp", "--container", "mcp"] ++
        ["--", "bash", "-c", script]

    args |> ClusterCase.kubectl_stdout() |> answered()
  end

  # The answer's status and body. Anything else fails with the status line at most: a body that
  # does not parse may hold the credential.
  defp answered({"HTTP/1.1 " <> rest, stderr, status}) do
    with [head, body] <- String.split(rest, "\r\n\r\n", parts: 2),
         {code, _reason} <- Integer.parse(head),
         {:ok, decoded} when is_map(decoded) <- Jason.decode(body) do
      {code, decoded}
    else
      _unread ->
        line = rest |> String.split("\r\n", parts: 2) |> hd()

        flunk(
          "the role's pod read an answer it could not parse, HTTP/1.1 #{line} " <>
            "(kubectl exited #{status}): #{String.slice(stderr, -2000, 2000)}"
        )
    end
  end

  defp answered({_stdout, stderr, status}) do
    flunk(
      "the internal listener gave the role's pod no HTTP answer (kubectl exited #{status}): " <>
        String.slice(stderr, -2000, 2000)
    )
  end

  @doc "The protected resource metadata of `environment`'s address, as a client first reads it."
  @spec metadata(String.t()) :: {:ok, Req.Response.t()} | {:error, Exception.t()}
  def metadata(environment),
    do: at(host(), "/.well-known/oauth-protected-resource/" <> environment, [])
end
