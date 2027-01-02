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
  # Beside it, in `own-people`, the same image asks as an ehos.yaml/v9 does (D-259): for the people
  # with a role in it there, and to check what they may do. people_client_test.exs asks the same
  # through the released client, with the agreement given by the released ehosctl.
  #
  # Not async: pulling the image and running its migration take a while, which the other cluster
  # tests' load would only stretch. What the workload can do while the governance plane is stopped
  # is in governance_stopped_test.exs.
  use Ehos.ClusterCase, async: false

  import Ehos.ClusterPeople, only: [decide: 2, decide: 3, deploy!: 2, eval!: 2]

  alias Ehos.Dev.Cluster

  # Two deployments, each through its candidate, before the first test.
  @moduletag timeout: :timer.minutes(25)
  @moduletag evidence: "D-81"

  @environment "people"
  @ledger "ledger.#{@environment}.ehos.localhost"
  @assertion_type "urn:ietf:params:oauth:client-assertion-type:jwt-bearer"

  # What an application that names its list asks for, and what a people manager can agree to.
  @own %{"list" => "application"}
  @own_checked %{"list" => "application", "capabilities" => "check"}

  @checks "/api/v1/people/capability-checks"
  @record "ledger.record_entry"

  setup_all do
    ledger = deploy!(@environment, "read")

    # Active is its pods ready; its route and certificate may take a moment more.
    await("ledger did not answer at #{@ledger}", 60, fn ->
      match?({401, %{"error" => "no_credential"}}, ledger_command())
    end)

    Map.put(ledger, :own, deploy!("own-people", @own_checked))
  end

  # The workload's credential, as the workload takes it: a `private_key_jwt` assertion signed with
  # its key, for the client credentials grant at EHOS's token endpoint.
  defp token_request(%{key: key, client_id: client_id}) do
    claims = %{
      "iss" => client_id,
      "sub" => client_id,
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
  defp status({:error, exception}), do: {:error, Ehos.ClusterBrowser.failure(exception)}

  # A gateway's error or a failed connection is asked again, with a new assertion, since an
  # assertion is used once: just after the governance plane comes back, Traefik answers 503 for a
  # moment, or, for the console's address it passes through (D-117), the connection fails.
  defp credential(ledger, tries \\ 10) do
    case token_request(ledger) do
      {:ok, %Req.Response{status: 200, body: %{"access_token" => token}}} ->
        token

      {:ok, %Req.Response{status: gateway}} when gateway in 502..504 and tries > 1 ->
        Process.sleep(1_000)
        credential(ledger, tries - 1)

      {:error, %Req.TransportError{}} when tries > 1 ->
        Process.sleep(1_000)
        credential(ledger, tries - 1)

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
  # refusal's code and detail, how many people a list held and their ids, whose list and which
  # capabilities the answer names, the next page's path, what a check answered of each id, and
  # whether one person read by id has a name. Not retried: each attempt that reaches EHOS is
  # recorded, and the tests count the records.
  defp api(token, method, path, sent \\ %{}) do
    result =
      request(path,
        method: method,
        headers: [{"authorization", "Bearer #{token}"}, {"content-type", "application/json"}],
        body: if(method == :get, do: nil, else: Jason.encode!(sent)),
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
      error: body["error"],
      people: if(is_list(body["people"]), do: length(body["people"])),
      ids: for(%{"id" => id} <- List.wrap(body["people"]), do: id),
      said: {body["list"], body["capabilities"]},
      next: result |> next_page() |> hidden(),
      checks:
        for(
          %{"person" => id, "holds_all" => holds?} <- List.wrap(body["checks"]),
          into: %{},
          do: {id, holds?}
        ),
      person: with(%{"id" => id, "name" => name} <- body["person"], do: {id, is_binary(name)})
    }
  end

  # The next page's path holds the email of the page's last person, and a failed match prints the
  # whole answer: kept in a function, which prints as one.
  defp hidden(nil), do: nil
  defp hidden(path), do: fn -> path end

  defp next_page({:ok, response}) do
    with [link | _] <- Req.Response.get_header(response, "link"),
         [_all, url] <- Regex.run(~r/<([^>]+)>;\s*rel="next"/, link),
         %URI{path: path, query: query} when is_binary(query) <- URI.parse(url) do
      path <> "?" <> query
    else
      _none -> nil
    end
  end

  defp next_page({:error, _exception}), do: nil

  defp refusals(token),
    do: eval!("refusals", workload_id: subject(token))

  # The workload's refused calls are rows up to 60 in a window that opens at the first it counts,
  # and lasts a minute (D-145). A run on the same cluster less than a minute after another finds
  # part of it spent, so this waits until the window the latest refused call fell in has closed:
  # it opened no later than that call.
  defp await_refused_calls_window(token) do
    case eval!("refused_call_age", workload_id: subject(token)) do
      %{"age_ms" => age} when is_integer(age) and age < 61_000 -> Process.sleep(61_000 - age)
      _none_or_old -> :ok
    end
  end

  @tag evidence: "FM-20"
  test "the workload reads the people only while a people manager agrees, each refusal recorded",
       context do
    token = credential(context)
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
       context do
    assert %{"agreed" => _id} = decide("agree", context)
    on_exit(fn -> decide("withdraw", context) end)

    token = credential(context)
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
            # D-259: decided by the check of the people agreement.
            {:post, "/api/people/capability-checks"},
            # D-140: sending mail admits a workload too, decided by its mail agreement.
            {:post, "/api/mail"}
          ],
          do: {verb, String.replace(path, ":id", id)}

    assert length(routes) >= 7

    for {verb, path} <- routes do
      assert match?(
               %{
                 status: 403,
                 detail:
                   "An application's credential may only read the people, check what they may do " <>
                     "in the application, and send mail."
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

  # The people of `run` that an application's list holds, one on a page, from the first page to the
  # last, and how many pages there were.
  defp own_pages(token, run, filter \\ "") do
    first = "/api/v1/people?in=application&limit=1&q=own-#{run}-" <> filter

    pages =
      Stream.unfold(first, fn
        nil ->
          nil

        path ->
          page = api(token, :get, path)
          assert {page.status, page.people} == {200, 1}
          assert {"application", _capabilities} = page.said
          {page.ids, page.next && page.next.()}
      end)
      |> Enum.take(10)

    {pages |> List.flatten() |> Enum.sort(), length(pages)}
  end

  # Compared with `==`, never asserted bare: ExUnit prints the arguments of a bare call that fails,
  # and one is the credential.
  defp may_record?(token, id) do
    assert %{status: 200, checks: %{^id => may?}} =
             api(token, :post, @checks, %{people: [id], capabilities: [@record]})

    may?
  end

  # A clerk, who may record an entry, and an auditor, who may not, each joined, named and bound
  # their role in `own-people`; and a stranger, joined, named and bound nothing there.
  defp own_people(own) do
    run = System.system_time(:millisecond)

    %{"clerk" => _, "auditor" => _, "stranger" => _} =
      people = decide("own_people", own, run: run)

    {run, people}
  end

  @tag evidence: "D-259"
  test "an application agreed only its own people lists them on each page, and neither the company nor the check",
       %{own: own} do
    {run, %{"clerk" => clerk, "auditor" => auditor}} = own_people(own)
    token = credential(own)

    # The deployment asks for the check too: the people manager agrees to less.
    assert %{"agreed" => _id} = decide("agree", own, parts: @own)
    on_exit(fn -> decide("withdraw", own) end)

    assert own_pages(token, run) == {Enum.sort([clerk["id"], auditor["id"]]), 2}

    assert %{status: 403, error: "not_agreed", people: nil} =
             api(token, :get, "/api/v1/people?in=company")

    # It must say which list, so that it is never given one that it did not mean.
    assert %{status: 422, error: "invalid", people: nil} = api(token, :get, "/api/v1/people")

    check = %{people: [clerk["id"]], capabilities: [@record]}

    assert %{status: 403, error: "not_agreed", checks: none} = api(token, :post, @checks, check)
    assert none == %{}

    assert %{status: 403, error: "not_agreed", people: nil} =
             api(token, :get, "/api/v1/people?in=application&capability=#{@record}")
  end

  @tag evidence: "D-259"
  test "a person whose role is taken away is off the next list and may not in the next check, and still has a name by id",
       %{own: own} do
    {run, %{"clerk" => clerk, "auditor" => auditor, "stranger" => stranger}} = own_people(own)
    token = credential(own)

    assert %{"agreed" => _id} = decide("agree", own, parts: @own_checked)
    on_exit(fn -> decide("withdraw", own) end)

    assert own_pages(token, run, "&capability=#{@record}") == {[clerk["id"]], 1}
    assert may_record?(token, clerk["id"]) == true
    assert may_record?(token, auditor["id"]) == false
    assert may_record?(token, stranger["id"]) == false

    assert %{"unbound" => _id} = decide("unbind", own, binding_id: clerk["binding_id"])

    # The next calls, with the credential it already holds.
    assert own_pages(token, run) == {[auditor["id"]], 1}

    assert %{status: 200, people: 0} =
             api(
               token,
               :get,
               "/api/v1/people?in=application&capability=#{@record}&q=own-#{run}-"
             )

    assert may_record?(token, clerk["id"]) == false

    # A record that names them keeps a name to show.
    assert %{status: 200, person: named} = api(token, :get, "/api/v1/people/#{clerk["id"]}")
    assert named == {clerk["id"], true}
  end

  @tag evidence: "D-259"
  test "a withdrawn agreement refuses the next list, the next check and the next person by id",
       %{own: own} do
    {_run, %{"clerk" => clerk}} = own_people(own)
    token = credential(own)

    calls = [
      {:get, "/api/v1/people?in=application", %{}},
      {:get, "/api/v1/people/#{clerk["id"]}", %{}},
      {:post, @checks, %{people: [clerk["id"]], capabilities: [@record]}}
    ]

    statuses = fn ->
      for {method, path, sent} <- calls, do: api(token, method, path, sent).status
    end

    assert %{"agreed" => _id} = decide("agree", own, parts: @own_checked)
    assert statuses.() == [200, 200, 200]

    assert %{"withdrawn" => _id} = decide("withdraw", own)
    assert statuses.() == [403, 403, 403]
  end

  # D-82: someone bound only an application's role signs in, with the one-time link an
  # invitation makes, and the console shows them nothing of the platform.
  @tag evidence: "D-82"
  test "a person bound only an application's role signs in and sees no Environments or Resources",
       context do
    # The link lives 15 minutes, so it is made here rather than before the module's tests.
    %{"sign_in" => sign_in} =
      decide("clerk", context, run: System.system_time(:millisecond))

    session = sign_in!(sign_in)

    home =
      case browse("/", session) do
        {:ok, %Req.Response{status: 200, body: body}} -> body
        other -> flunk("the console's home answered #{inspect(status(other))}")
      end

    assert String.contains?(home, ~s|href="/account/roles"|), "the console shows no navigation"

    refute String.contains?(home, ~s|href="/installation/environments"|),
           "the console links Environments"

    refute String.contains?(home, ~s|href="/installation/resources"|),
           "the console links Resources"

    for path <- [
          "/installation/environments",
          "/installation/environments/#{@environment}",
          "/installation/resources"
        ] do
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
