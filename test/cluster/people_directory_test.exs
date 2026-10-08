defmodule Ehos.Cluster.PeopleDirectoryTest do
  # Stage 11's closing test (TESTING.md, "What closes each stage"): an application deployed through
  # EHOS reads the company's people as itself, only while a people manager agrees (D-81), and a
  # person who runs nothing of the platform sees none of it (D-82), each shown from outside EHOS,
  # through the cluster's ingress.
  #
  # The application is `ehos-ledger`'s image, by digest, with its manifest raised to
  # `ehos.manifest/v3` asking for the people, in an environment of its own, `people`, so that Stage
  # 5's tests keep `production`. Its workload's key is the one the operator made, read from the
  # Secret it wrote, and the test takes the workload's credential with it as the workload would.
  # ehos-ledger has no pages, so the page that says EHOS cannot be reached is not shown here:
  # appunite-equipment showed it in step 9 (#294).
  #
  # Not async: one test scales the governance plane to zero, and puts it back, ready, before the
  # next.
  use Ehos.ClusterCase, async: false

  alias Ehos.Dev.Cluster

  @moduletag timeout: :timer.minutes(15)
  @moduletag evidence: "D-81"

  @script "test/support/cluster/people_directory.exs"
  @marker "PEOPLE_DIRECTORY"
  @image Ehos.FirstDeployment.image()
  @environment "people"
  @env_namespace "ehos-env-people"
  @client_id "ledger/people"
  @governance ["-n", "ehos-system", "deployment/ehos-governance"]
  @assertion_type "urn:ietf:params:oauth:client-assertion-type:jwt-bearer"

  setup_all do
    require_pull_credential!(@image)

    deployed =
      governance_eval!(@script, @marker,
        action: "deploy",
        environment: @environment,
        image: @image,
        manifest: manifest(),
        run: System.system_time(:millisecond)
      )

    # Matched without printing it: what does not match would show the sign-in link in CI's log.
    context =
      case deployed do
        %{"deployment" => d, "application_id" => a, "environment_id" => e, "sign_in" => s} ->
          %{deployment: d, application_id: a, environment_id: e, sign_in: s}

        other ->
          flunk("#{@script} printed #{inspect(Map.keys(other))}")
      end

    # An earlier run may have left its agreement in place.
    _withdrawn = decide("withdraw", context)

    await_deployment(context.deployment, "active", 300)

    Map.put(context, :key, workload_key())
  end

  # D-81: ehos-ledger's v2 manifest as a v3 that asks to read the people, as
  # test/ehos_web/workload_people_api_test.exs raises it.
  defp manifest do
    Ehos.FirstDeployment.manifest()
    |> File.read!()
    |> Jason.decode!()
    |> Map.merge(%{"schema" => "ehos.manifest/v3", "ehos_yaml" => "ehos.yaml/v3"})
    |> put_in(["needs", "people"], "read")
    |> Jason.encode!()
  end

  defp decide(action, context) do
    governance_eval!(@script, @marker,
      action: action,
      application_id: context.application_id,
      environment_id: context.environment_id
    )
  end

  # The private key the operator made for the workload, in the Secret it mounts (D-81), once the
  # deployment that asks for the people is active.
  defp workload_key do
    await("the operator made no key for ledger in #{@env_namespace}", 60, fn ->
      case kubectl([
             "-n",
             @env_namespace,
             "get",
             "secret",
             "ehos-sign-in-key-ledger",
             "-o",
             "jsonpath={.data.client\\.jwk}"
           ]) do
        {output, 0} ->
          case output |> last_line() |> Base.decode64() do
            {:ok, json} -> Jason.decode!(json)
            :error -> nil
          end

        _missing ->
          nil
      end
    end)
  end

  # The workload's credential, as the workload takes it: a `private_key_jwt` assertion signed with
  # its key, for the client credentials grant at EHOS's token endpoint.
  defp token_request(key) do
    claims = %{
      "iss" => @client_id,
      "sub" => @client_id,
      "aud" => "https://#{Cluster.host()}/oauth/token",
      "jti" => Ecto.UUID.generate(),
      "iat" => System.os_time(:second),
      "exp" => System.os_time(:second) + 60
    }

    {_modules, assertion} =
      key
      |> JOSE.JWK.from_map()
      |> JOSE.JWT.sign(%{"alg" => "Ed25519", "kid" => key["kid"]}, claims)
      |> JOSE.JWS.compact()

    request("/oauth/token",
      method: :post,
      headers: [{"content-type", "application/x-www-form-urlencoded"}],
      body:
        URI.encode_query(%{
          "grant_type" => "client_credentials",
          "client_assertion_type" => @assertion_type,
          "client_assertion" => assertion
        }),
      retry: false
    )
  end

  defp credential(key) do
    assert {:ok, %Req.Response{status: 200, body: %{"access_token" => token}}} =
             token_request(key)

    token
  end

  # The principal a credential names: the workload's id (D-81).
  defp subject(token) do
    [_header, payload, _signature] = String.split(token, ".")
    payload |> Base.url_decode64!(padding: false) |> Jason.decode!() |> Map.fetch!("sub")
  end

  defp api(token, method, path) do
    {:ok, response} =
      request(path,
        method: method,
        headers: [{"authorization", "Bearer #{token}"}, {"content-type", "application/json"}],
        body: if(method == :get, do: nil, else: "{}")
      )

    response
  end

  defp refusals(token),
    do: governance_eval!(@script, @marker, action: "refusals", workload_id: subject(token))

  @tag evidence: "FM-20"
  test "the workload reads the people only while a people manager agrees, each refusal recorded",
       %{key: key} = context do
    token = credential(key)
    before = refusals(token)

    # Before agreement (P-6, FM-21).
    assert %Req.Response{status: 403} = api(token, :get, "/api/people")

    # Agreed: it lists them.
    assert %{"agreed" => _id} = decide("agree", context)

    assert %Req.Response{status: 200, body: %{"people" => [_ | _]}} =
             api(token, :get, "/api/people")

    # Withdrawn: its next call, with the credential it already holds, is refused (FM-20).
    assert %{"withdrawn" => _id} = decide("withdraw", context)
    assert %Req.Response{status: 403} = api(token, :get, "/api/people")

    assert Map.get(refusals(token), "person.read", 0) == Map.get(before, "person.read", 0) + 2
  end

  @tag evidence: "FM-21"
  test "the workload's credential is refused at every other route of EHOS's API, and recorded",
       %{key: key} = context do
    assert %{"agreed" => _id} = decide("agree", context)
    on_exit(fn -> decide("withdraw", context) end)

    token = credential(key)
    before = refusals(token)
    id = Ecto.UUID.generate()

    routes =
      for %{path: "/api" <> _ = path, verb: verb} <- Phoenix.Router.routes(EhosWeb.Router),
          {verb, path} not in [{:get, "/api/people"}, {:get, "/api/people/:id"}],
          do: {verb, String.replace(path, ":id", id)}

    assert length(routes) >= 7

    for {verb, path} <- routes do
      assert %Req.Response{status: 403, body: %{"errors" => %{"detail" => detail}}} =
               api(token, verb, path)

      assert detail =~ "may only read the people", "#{verb} #{path}"
    end

    assert Map.get(refusals(token), "api.call", 0) ==
             Map.get(before, "api.call", 0) + length(routes)
  end

  @tag evidence: "P-7"
  test "with the governance plane stopped, the workload can take no credential and read no one",
       %{key: key} = context do
    assert %{"agreed" => _id} = decide("agree", context)
    token = credential(key)

    replicas = kubectl!(["get", "-o", "jsonpath={.spec.replicas}" | @governance]) |> last_line()
    kubectl!(["scale", "--replicas=0" | @governance])

    on_exit(fn ->
      kubectl!(["scale", "--replicas=#{replicas}" | @governance])
      kubectl!(["rollout", "status", "--timeout=5m" | @governance])
      decide("withdraw", context)
    end)

    kubectl!([
      "-n",
      "ehos-system",
      "wait",
      "--for=delete",
      "pod",
      "-l",
      "app.kubernetes.io/component=governance",
      "--timeout=2m"
    ])

    # Traefik may take a moment to see the governance plane's endpoints gone.
    await("EHOS's address did not answer 503", 30, fn ->
      match?({:ok, %Req.Response{status: 503}}, request("/api/people", retry: false))
    end)

    assert {:ok, %Req.Response{status: 503}} = token_request(key)

    assert {:ok, %Req.Response{status: 503}} =
             request("/api/people",
               headers: [{"authorization", "Bearer #{token}"}],
               retry: false
             )
  end

  # D-82: someone bound only an application's role signs in, with the one-time link an
  # invitation makes, and the console shows them nothing of the platform.
  @tag evidence: "D-82"
  test "a person bound only an application's role signs in and sees no Environments or Resources",
       %{sign_in: sign_in} do
    session = sign_in!(sign_in)

    assert {:ok, %Req.Response{status: 200, body: home}} = browse("/", session)
    assert home =~ ~s|href="/me"|
    refute home =~ ~s|href="/environments"|
    refute home =~ ~s|href="/resources"|

    for path <- ["/environments", "/environments/#{@environment}", "/resources"] do
      assert {:ok, %Req.Response{status: 302} = refused} = browse(path, session)
      assert Req.Response.get_header(refused, "location") == ["/"], path
    end
  end

  defp browse(path, cookie),
    do: request(path, headers: [{"cookie", cookie}], redirect: false)

  # The link's page, then the form it holds, as a browser submits it: the session's cookie from the
  # page, its CSRF token, and the link's token. Returns the signed-in session's cookie. Nothing
  # here may print the link or a cookie: a failure message can reach CI's log.
  defp sign_in!(path) do
    "/people/log-in/" <> token = path
    {:ok, %Req.Response{status: 200} = page} = request(path, redirect: false)

    [csrf] =
      Regex.run(~r/<meta name="csrf-token" content="([^"]+)"/, page.body, capture: :all_but_first) ||
        flunk("the sign-in page holds no CSRF token")

    {:ok, %Req.Response{status: 302} = signed_in} =
      request("/people/log-in?_action=confirmed",
        method: :post,
        headers: [
          {"cookie", session_cookie(page)},
          {"content-type", "application/x-www-form-urlencoded"}
        ],
        body: URI.encode_query(%{"_csrf_token" => csrf, "person[token]" => token}),
        redirect: false
      )

    assert Req.Response.get_header(signed_in, "location") == ["/"]
    session_cookie(signed_in)
  end

  defp session_cookie(response) do
    case for(
           header <- Req.Response.get_header(response, "set-cookie"),
           String.starts_with?(header, "_ehos_key="),
           do: header |> String.split(";") |> hd()
         ) do
      [cookie | _] -> cookie
      [] -> flunk("the response set no session cookie")
    end
  end
end
