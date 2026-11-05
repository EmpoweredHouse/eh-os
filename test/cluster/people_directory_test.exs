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
  @env_namespace "ehos-env-#{@environment}"
  @client_id "ledger/#{@environment}"
  @ledger "ledger.#{@environment}.ehos.localhost"
  @governance ["-n", "ehos-system", "deployment/ehos-governance"]
  @assertion_type "urn:ietf:params:oauth:client-assertion-type:jwt-bearer"

  setup_all do
    require_pull_credential!(@image)

    deployed =
      governance_eval!(@script, @marker,
        action: "deploy",
        environment: @environment,
        image: @image,
        manifest: manifest()
      )

    context =
      case deployed do
        %{"deployment" => d, "application_id" => a, "environment_id" => e} ->
          %{deployment: d, application_id: a, environment_id: e}

        other ->
          flunk("#{@script} printed #{inspect(Map.keys(other))}")
      end

    # An earlier run may have left its agreement in place.
    _withdrawn = decide("withdraw", context)

    # The installation's credential, copied into the environment, which the kubelet pulls with.
    await("the pull credential was not copied into #{@env_namespace}", 60, fn ->
      match?({_output, 0}, kubectl(["-n", @env_namespace, "get", "secret", "ehos-pull"]))
    end)

    await_deployment(context.deployment, "active", 600)

    # Active is its pods ready; its route and certificate may take a moment more.
    await("ledger did not answer at #{@ledger}", 60, fn ->
      match?({401, %{"error" => "no_credential"}}, ledger_command())
    end)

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
      kubectl([
        "-n",
        @env_namespace,
        "get",
        "secret",
        "ehos-sign-in-key-ledger",
        "-o",
        "jsonpath={.data.client\\.jwk}"
      ])
      |> decoded_key()
    end)
  end

  # Never `decode!`: its error would quote the key.
  defp decoded_key({output, 0}) do
    with {:ok, json} <- output |> last_line() |> Base.decode64(),
         {:ok, key} <- Jason.decode(json) do
      key
    else
      _undecoded -> nil
    end
  end

  defp decoded_key(_missing), do: nil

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

  # What a failure may show of a response: its status, never its body or headers, which can hold a
  # credential, a cookie or the people's names (a failure message can reach CI's log).
  defp status({:ok, %Req.Response{status: status}}), do: status
  defp status({:error, exception}), do: {:error, exception.__struct__}

  # A gateway's error or a failed connection is asked again, with a new assertion, since an
  # assertion is used once: just after the governance plane comes back, Traefik answers 503 for a
  # moment, or, for the console's address it passes through (D-117), the connection fails.
  defp credential(key, tries \\ 10) do
    case token_request(key) do
      {:ok, %Req.Response{status: 200, body: %{"access_token" => token}}} ->
        token

      {:ok, %Req.Response{status: gateway}} when gateway in 502..504 and tries > 1 ->
        Process.sleep(1_000)
        credential(key, tries - 1)

      {:error, %Req.TransportError{}} when tries > 1 ->
        Process.sleep(1_000)
        credential(key, tries - 1)

      other ->
        flunk("the token endpoint answered #{inspect(status(other))}")
    end
  end

  # The principal a credential names: the workload's id (D-81).
  # Never a bare match: its error would print the token.
  defp subject(token) do
    with [_header, payload, _signature] <- String.split(token, "."),
         {:ok, json} <- Base.url_decode64(payload, padding: false),
         {:ok, %{"sub" => sub}} <- Jason.decode(json) do
      sub
    else
      _other -> flunk("the workload's credential is not a JWT naming a subject")
    end
  end

  # A call of EHOS's API as the workload, summed up as what a failure may show: the status, the
  # refusal's detail, and how many people a list held. Not retried: each attempt that reaches EHOS
  # is recorded, and the tests count the records.
  defp api(token, method, path) do
    result =
      request(path,
        method: method,
        headers: [{"authorization", "Bearer #{token}"}, {"content-type", "application/json"}],
        body: if(method == :get, do: nil, else: "{}"),
        retry: false
      )

    body =
      case result do
        {:ok, %Req.Response{body: %{} = body}} -> body
        _other -> %{}
      end

    %{
      status: status(result),
      # EHOS's API answers its refusals as {"error", "message"} (#328, #335).
      detail: get_in(body, ["errors", "detail"]) || body["message"],
      people: if(is_list(body["people"]), do: length(body["people"]))
    }
  end

  defp refusals(token),
    do: governance_eval!(@script, @marker, action: "refusals", workload_id: subject(token))

  # The workload's refused calls are rows up to 60 in a window that opens at the first it counts,
  # and lasts a minute (D-145). A run on the same cluster less than a minute after another finds
  # part of it spent, so this waits until the window the latest refused call fell in has closed:
  # it opened no later than that call.
  defp await_refused_calls_window(token) do
    case governance_eval!(@script, @marker,
           action: "refused_call_age",
           workload_id: subject(token)
         ) do
      %{"age_ms" => age} when is_integer(age) and age < 61_000 -> Process.sleep(61_000 - age)
      _none_or_old -> :ok
    end
  end

  @tag evidence: "FM-20"
  test "the workload reads the people only while a people manager agrees, each refusal recorded",
       %{key: key} = context do
    token = credential(key)
    before = refusals(token)

    # Before agreement, refused as reading the people is refused (P-6, FM-21).
    assert %{status: 403, detail: "Reading the people needs ehos.people.read" <> _} =
             api(token, :get, "/api/v1/people")

    # Agreed: it lists them.
    assert %{"agreed" => _id} = decide("agree", context)
    assert %{status: 200, people: people} = api(token, :get, "/api/v1/people")
    # `nil > 0` holds in Erlang's term order, so the count is checked to be one.
    assert is_integer(people) and people > 0

    # Withdrawn: its next call, with the credential it already holds, is refused (FM-20).
    assert %{"withdrawn" => _id} = decide("withdraw", context)

    assert %{status: 403, detail: "Reading the people needs ehos.people.read" <> _} =
             api(token, :get, "/api/v1/people")

    assert Map.get(refusals(token), "person.read", 0) == Map.get(before, "person.read", 0) + 2
  end

  @tag evidence: "FM-21"
  test "the workload's credential is refused at every other route of EHOS's API, and recorded up to its bound",
       %{key: key} = context do
    assert %{"agreed" => _id} = decide("agree", context)
    on_exit(fn -> decide("withdraw", context) end)

    token = credential(key)
    await_refused_calls_window(token)
    before = refusals(token)
    id = Ecto.UUID.generate()

    routes =
      for %{path: "/api" <> _ = path, verb: verb} = route <- Phoenix.Router.routes(EhosWeb.Router),
          # A path the API does not have is refused as no_route, for any credential (#1147).
          not EhosWeb.UnknownPathController.route?(route),
          {verb, String.replace_prefix(path, "/api/v1/", "/api/")} not in [
            {:get, "/api/people"},
            {:get, "/api/people/:id"},
            {:get, "/api/v1"},
            # D-140: sending mail admits a workload too, decided by its mail agreement.
            {:post, "/api/mail"}
          ],
          do: {verb, String.replace(path, ":id", id)}

    assert length(routes) >= 7

    for {verb, path} <- routes do
      assert match?(
               %{
                 status: 403,
                 detail: "An application's credential may only read the people and send mail."
               },
               api(token, verb, path)
             ),
             "#{verb} #{path} did not refuse the workload as a workload"
    end

    # Recorded up to 60 a minute of the workload's on its one governance node, the rest refused
    # unrecorded (#974, D-145): more routes than that are called here within the minute.
    recorded = Map.get(refusals(token), "api.call", 0) - Map.get(before, "api.call", 0)
    assert recorded == min(length(routes), 60)

    # Nor does sign-in's userinfo tell it anything: its credential names no person.
    assert status(request("/oauth/userinfo", headers: [{"authorization", "Bearer #{token}"}])) ==
             401
  end

  @tag evidence: "P-7"
  test "with the governance plane stopped, the workload can take no credential and read no one",
       %{key: key} = context do
    assert %{"agreed" => _id} = decide("agree", context)
    # Registered first, so it runs last, once the governance plane is back.
    on_exit(fn -> decide("withdraw", context) end)
    token = credential(key)

    replicas = kubectl!(["get", "-o", "jsonpath={.spec.replicas}" | @governance]) |> last_line()
    kubectl!(["scale", "--replicas=0" | @governance])

    on_exit(fn ->
      kubectl!(["scale", "--replicas=#{replicas}" | @governance])
      kubectl!(["rollout", "status", "--timeout=5m" | @governance])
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

    # Traefik may take a moment to see the governance plane's endpoints gone. Since the governance
    # plane ends its own TLS (D-117), nothing else answers for its address meanwhile.
    await("EHOS's address still answered", 30, fn ->
      match?({:error, _}, request("/api/v1/people", retry: false))
    end)

    assert status(token_request(key)) == {:error, Req.TransportError}

    assert status(
             request("/api/v1/people",
               headers: [{"authorization", "Bearer #{token}"}],
               retry: false
             )
           ) == {:error, Req.TransportError}

    # The application itself keeps serving and deciding at its address: a command without a
    # credential is refused by ledger, not by a gateway (P-7, FM-11).
    assert {401, %{"error" => "no_credential"}} = ledger_command()
  end

  # D-82: someone bound only an application's role signs in, with the one-time link an
  # invitation makes, and the console shows them nothing of the platform.
  @tag evidence: "D-82"
  test "a person bound only an application's role signs in and sees no Environments or Resources",
       context do
    # The link lives 15 minutes, so it is made here rather than before the module's tests.
    %{"sign_in" => sign_in} =
      governance_eval!(@script, @marker,
        action: "clerk",
        application_id: context.application_id,
        environment_id: context.environment_id,
        run: System.system_time(:millisecond)
      )

    session = sign_in!(sign_in)

    home =
      case browse("/", session) do
        {:ok, %Req.Response{status: 200, body: body}} -> body
        other -> flunk("the console's home answered #{inspect(status(other))}")
      end

    assert String.contains?(home, ~s|href="/me"|), "the console shows no navigation"
    refute String.contains?(home, ~s|href="/environments"|), "the console links Environments"
    refute String.contains?(home, ~s|href="/resources"|), "the console links Resources"

    for path <- ["/environments", "/environments/#{@environment}", "/resources"] do
      case browse(path, session) do
        {:ok, %Req.Response{status: 302} = refused} ->
          assert Req.Response.get_header(refused, "location") == ["/"], path

        other ->
          flunk("#{path} answered #{inspect(status(other))}, not a redirect to /")
      end
    end
  end

  # A command to ledger at its own address, through the ingress, verified against the cluster's CA.
  defp ledger_command do
    Req.post("https://127.0.0.1:#{cluster().https_port}/api/commands/ledger.record_entry",
      json: %{entry_id: "entry-#{System.unique_integer([:positive])}", amount: 100},
      headers: [host: @ledger],
      connect_options: [hostname: @ledger, transport_opts: [cacertfile: ca_file()]],
      retry: false,
      receive_timeout: 10_000
    )
    |> case do
      {:ok, response} -> {response.status, response.body}
      {:error, exception} -> {:error, exception.__struct__}
    end
  end

  defp browse(path, cookie),
    do: request(path, headers: [{"cookie", cookie}], redirect: false)

  # The link's page, then the form it holds, as a browser submits it: the session's cookie from the
  # page, its CSRF token, and the link's token. Returns the signed-in session's cookie. Nothing
  # here may print the link or a cookie: a failure message can reach CI's log.
  defp sign_in!(path) do
    "/people/log-in/" <> token = path

    page =
      case request(path, redirect: false) do
        {:ok, %Req.Response{status: 200} = page} -> page
        other -> flunk("the sign-in link's page answered #{inspect(status(other))}")
      end

    [csrf] =
      Regex.run(~r/<meta name="csrf-token" content="([^"]+)"/, page.body, capture: :all_but_first) ||
        flunk("the sign-in page holds no CSRF token")

    submitted =
      request("/people/log-in?_action=confirmed",
        method: :post,
        headers: [
          {"cookie", session_cookie(page)},
          {"content-type", "application/x-www-form-urlencoded"}
        ],
        body: URI.encode_query(%{"_csrf_token" => csrf, "person[token]" => token}),
        redirect: false
      )

    case submitted do
      {:ok, %Req.Response{status: 302} = signed_in} ->
        if Req.Response.get_header(signed_in, "location") != ["/"],
          do: flunk("signing in sent the person somewhere else than /")

        session_cookie(signed_in)

      other ->
        flunk("signing in answered #{inspect(status(other))}, not a redirect")
    end
  end

  defp session_cookie(response) do
    case for(
           header <- Req.Response.get_header(response, "set-cookie"),
           String.starts_with?(header, "__Host-ehos_key="),
           do: header |> String.split(";") |> hd()
         ) do
      [cookie | _] -> cookie
      [] -> flunk("the response set no session cookie")
    end
  end
end
