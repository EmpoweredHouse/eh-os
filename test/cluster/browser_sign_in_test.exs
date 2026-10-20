defmodule Ehos.Cluster.BrowserSignInTest do
  # Stage 9's closing test (TESTING.md, "What closes each stage"; #198): a person signs in to the
  # pages of an application EHOS deployed, through EHOS (D-64), as a browser would, over HTTP with a
  # cookie jar and no browser: the application sends them to EHOS, EHOS to the application's
  # callback, and the application's pages then send commands as them.
  #
  # The application is `ehos-ledger`'s image, by digest, whose pages send a command as the person
  # (`/session/api`), to another application with the credential EHOS issues them there
  # (`/session/applications/<name>/commands/<capability>`), and grant and revoke a role under the
  # person's rule through `EhOsContract.Auth.Grants` (`/session/grants`, D-112). That other
  # application is an earlier ehos-ledger image deployed as `journal`: EHOS names every capability
  # under its application, and the image's engine knows only `ledger.*`, so `journal` refuses the
  # person's command as
  # `missing_capability`, which it decides only for a credential it verified; one it did not verify
  # is a 401. Both are deployed in an environment of their own, `signin`, so that the other closing
  # tests keep theirs.
  #
  # A credential lives ten minutes (`Ehos.Credentials.lifetime_seconds/0`), and is not shortened
  # for the test, which would need a configuration EHOS does not have (#198). The checks that need
  # one to expire share one wait, in one test.
  #
  # Not async: one test scales the governance plane to zero, and puts it back, ready, before the
  # next. Nothing here prints a link, a cookie, a code or a credential: a failure message can reach
  # CI's log.
  use Ehos.ClusterCase, async: false

  alias Ehos.Dev.Cluster

  @moduletag timeout: :timer.minutes(30)
  @moduletag evidence: "D-64"

  @script "test/support/cluster/browser_sign_in.exs"
  @marker "BROWSER_SIGN_IN"
  # ehos-ledger's CI on 702b80d (run 39503473425, EmpoweredHouse/ehos-ledger#11) pushed this index,
  # whose pages grant and revoke a role under the person's rule.
  @image "ghcr.io/empoweredhouse/ehos-ledger@sha256:e1efae4130afe63adc2e1d5d313d022971071210f17c1c2c0801e0ed98d1dbfb"
  # journal's: the image from before eh_os_contract_auth refused to start under an application
  # name other than its domain's (eh-os-contract #180), which ledger's image now does.
  @journal_image "ghcr.io/empoweredhouse/ehos-ledger@sha256:b05ff29313806d477670ef96ba1dfa50617e5f2303076546460653802be4cf5c"
  @environment "signin"
  @env_namespace "ehos-env-#{@environment}"
  @ledger "ledger.#{@environment}.ehos.localhost"
  @journal "journal.#{@environment}.ehos.localhost"
  @governance ["-n", "ehos-system", "deployment/ehos-governance"]
  @lifetime Ehos.Credentials.lifetime_seconds()

  setup_all do
    require_pull_credential!(@image)

    %{"deployments" => deployments, "environment_id" => environment_id} =
      governance_eval!(@script, @marker,
        action: "deploy",
        environment: @environment,
        images: %{"ledger" => @image, "journal" => @journal_image},
        manifests: %{"ledger" => manifest("ledger"), "journal" => manifest("journal")}
      )

    # An earlier run may have left its agreement in place.
    context = %{
      environment_id: environment_id,
      application_ids: Map.new(deployments, fn {name, d} -> {name, d["application_id"]} end)
    }

    _withdrawn = decide("withdraw", context)

    await("the pull credential was not copied into #{@env_namespace}", 60, fn ->
      match?({_output, 0}, kubectl(["-n", @env_namespace, "get", "secret", "ehos-pull"]))
    end)

    for {_name, %{"deployment" => deployment}} <- deployments,
        do: await_deployment(deployment, "active", 600)

    # EHOS itself, which a run just after an install reached before it answered.
    await("EHOS did not answer", 60, fn ->
      match?({:ok, %Req.Response{status: 200}}, request("/", retry: false))
    end)

    # Active is its pods ready; its route and certificate may take a moment more.
    for host <- [@ledger, @journal] do
      await("#{host} did not answer", 60, fn ->
        match?(
          {:ok, %Req.Response{status: 401}},
          at(host, "/api/commands/ledger.record_entry", method: :post, json: %{})
        )
      end)
    end

    context
  end

  # ehos-ledger's manifest, under `name`, from its `ehos.yaml/v2`: `ledger` signs people in, names
  # `journal`, whose pages it calls (D-69, D-70), and lets a clerk grant `ledger.auditor`, as its
  # domain's `may_grant:` does, which makes it an `ehos.manifest/v5` (D-112); `journal` signs nobody
  # in, and stays a v2.
  defp manifest(name) do
    document =
      Ehos.FirstDeployment.manifest()
      |> File.read!()
      |> Jason.decode!()
      |> rename(name)
      |> Map.put("ehos_yaml", "ehos.yaml/v2")

    if name == "ledger" do
      document
      |> Map.put("schema", "ehos.manifest/v5")
      |> Map.put("sign_in", %{"applications" => ["journal"]})
      |> update_in(["offers", "roles"], &Enum.map(&1, fn role -> with_rule(role) end))
      |> tap(&ruled!/1)
      |> Jason.encode!()
    else
      Jason.encode!(document)
    end
  end

  defp with_rule(%{"name" => "ledger.clerk"} = role),
    do: Map.put(role, "may_grant", ["ledger.auditor"])

  defp with_rule(role), do: role

  # A fixture without `ledger.clerk` would deploy no rule, and every grant would be refused at the
  # exchange for a reason it does not say.
  defp ruled!(document) do
    unless Enum.any?(document["offers"]["roles"], &Map.has_key?(&1, "may_grant")),
      do: flunk("ledger's manifest has no ledger.clerk to give the grant rule to")
  end

  defp rename(document, "ledger"), do: document
  defp rename(document, name), do: Ehos.AuthorityFixtures.rename_manifest_v2(document, name)

  defp decide(action, context) do
    governance_eval!(@script, @marker,
      action: action,
      client: "ledger",
      application_id: context.application_ids["journal"],
      environment_id: context.environment_id
    )
  end

  # A person bound `roles`, with the one-time link an invitation makes (it lives 15 minutes, so it
  # is made by the test that uses it), signed in to EHOS's console with it, as a browser: their
  # cookie jar, their id, and the bindings' ids.
  defp person(context, roles) do
    email =
      "person-#{System.unique_integer([:positive])}-#{System.os_time(:millisecond)}@sign-in.test"

    %{"person_id" => id, "bindings" => bindings, "sign_in" => link} =
      governance_eval!(@script, @marker,
        action: "person",
        email: email,
        roles: roles,
        environment_id: context.environment_id,
        application_ids: context.application_ids
      )

    %{email: email, id: id, bindings: bindings, jar: console_sign_in!(link)}
  end

  ## A browser: requests through the cluster's ingress, by host, with a cookie jar of each host's
  ## cookies, as names to values.

  defp at(host, path, opts) do
    {jar, opts} = Keyword.pop(opts, :jar, %{})

    cookies =
      jar
      |> Map.get(host, %{})
      |> Enum.map_join("; ", fn {name, value} -> "#{name}=#{value}" end)

    headers = if cookies == "", do: [], else: [{"cookie", cookies}]

    Req.request(
      [
        url: "https://127.0.0.1:#{cluster().https_port}#{path}",
        headers: [{"host", host} | headers] ++ Keyword.get(opts, :headers, []),
        connect_options: [hostname: host, transport_opts: [cacertfile: ca_file()]],
        redirect: false,
        retry: false,
        receive_timeout: 20_000
      ] ++ Keyword.drop(opts, [:headers])
    )
  end

  # A navigation, as a browser makes one: it accepts HTML, and its cookies are kept.
  defp navigate(jar, url) do
    %URI{host: host, path: path, query: query} = URI.parse(url)
    path = if query, do: path <> "?" <> query, else: path

    case at(host, path,
           jar: jar,
           headers: [{"accept", "text/html"}, {"sec-fetch-mode", "navigate"}]
         ) do
      {:ok, response} -> {keep(jar, host, response), response}
      # Never the whole path: a sign-in link's is a credential.
      {:error, exception} -> flunk("#{host} #{first_segment(url)}: #{inspect(reason(exception))}")
    end
  end

  defp first_segment(url),
    do: "/" <> (url |> URI.parse() |> Map.get(:path, "/") |> Path.split() |> Enum.at(1, ""))

  defp reason(%{reason: reason}), do: reason
  defp reason(exception), do: exception.__struct__

  # A cookie the response deletes (`Max-Age=0`, as Plug deletes one) leaves the jar, as a browser
  # drops it; Path and Domain are not kept, since every cookie here is the host's own at `/`.
  defp keep(jar, host, response) do
    Enum.reduce(Req.Response.get_header(response, "set-cookie"), jar, fn header, jar ->
      [pair | attributes] = String.split(header, ";")
      [name, value] = String.split(pair, "=", parts: 2)
      name = String.trim(name)
      deleted? = Enum.any?(attributes, &(String.trim(&1) |> String.downcase() == "max-age=0"))
      cookies = Map.get(jar, host, %{})

      cookies =
        if deleted?, do: Map.delete(cookies, name), else: Map.put(cookies, name, value)

      Map.put(jar, host, cookies)
    end)
  end

  defp location(response) do
    case Req.Response.get_header(response, "location") do
      [location] -> location
      _none -> flunk("answered #{response.status} without one location")
    end
  end

  # What a failure may show of a response: its status, never its body or headers.
  defp status({:ok, %Req.Response{status: status}}), do: status
  defp status({:error, exception}), do: {:error, exception.__struct__}

  # The link's page, then the form it holds, as a browser submits it: the session's cookie from the
  # page, its CSRF token, and the link's token. Returns the jar holding EHOS's console session.
  defp console_sign_in!("/people/log-in/" <> token = path) do
    host = Cluster.host()
    {jar, page} = navigate(%{}, "https://#{host}#{path}")
    if page.status != 200, do: flunk("the sign-in link's page answered #{page.status}")

    [csrf] =
      Regex.run(~r/<meta name="csrf-token" content="([^"]+)"/, page.body, capture: :all_but_first) ||
        flunk("the sign-in page holds no CSRF token")

    case at(host, "/people/log-in?_action=confirmed",
           jar: jar,
           method: :post,
           headers: [{"content-type", "application/x-www-form-urlencoded"}],
           body: URI.encode_query(%{"_csrf_token" => csrf, "person[token]" => token})
         ) do
      {:ok, %Req.Response{status: 302} = signed_in} -> keep(jar, host, signed_in)
      other -> flunk("signing in to EHOS answered #{inspect(status(other))}, not a redirect")
    end
  end

  # Signing in to ledger's pages as a browser does: ledger sends it to EHOS, which knows the person
  # from its console session and sends it back to ledger's callback with a code, which ledger
  # exchanges. Returns the jar, or the status EHOS answered when it did not send the browser back.
  defp sign_in_to_ledger(jar) do
    {jar, to_ehos} = navigate(jar, "https://#{@ledger}/auth/ehos/sign-in")
    if to_ehos.status != 302, do: flunk("ledger's sign-in answered #{to_ehos.status}")

    authorize = location(to_ehos)

    if URI.parse(authorize).host != Cluster.host(),
      do: flunk("ledger's sign-in sent the browser to another host than EHOS")

    case navigate(jar, authorize) do
      {jar, %Req.Response{status: 302} = back} ->
        callback = location(back)

        if URI.parse(callback).host != @ledger or
             URI.parse(callback).path != "/auth/ehos/callback",
           do: flunk("EHOS sent the browser elsewhere than ledger's callback")

        {jar, home} = navigate(jar, callback)
        if home.status != 302, do: flunk("ledger's callback answered #{home.status}")
        {:signed_in, jar}

      {_jar, refused} ->
        {:refused, refused.status}
    end
  end

  defp signed_in!(jar) do
    case sign_in_to_ledger(jar) do
      {:signed_in, jar} -> jar
      {:refused, status} -> flunk("EHOS answered #{status} to the sign-in")
    end
  end

  # A command from ledger's page, as the page sends one: JSON, with the page's CSRF token, from the
  # session the cookie names. Returns the jar, and the answer's status and decoded body apart from
  # it, so that an assertion on the answer never prints a cookie.
  defp page_command(jar, path, body), do: page_request(jar, :post, path, json: body)

  # `opts`, Req's: `json:` for a body, or none.
  defp page_request(jar, method, path, opts) do
    # ledger's `/` is not behind its session plug, so reading the token renews and ends nothing:
    # the command is the request whose session is decided.
    {jar, page} = navigate(jar, "https://#{@ledger}/")
    if page.status != 200, do: flunk("ledger's page answered #{page.status}")

    [csrf] =
      Regex.run(~r/<meta name="csrf-token" content="([^"]+)"/, page.body, capture: :all_but_first) ||
        flunk("ledger's page holds no CSRF token")

    case at(
           @ledger,
           path,
           [
             jar: jar,
             method: method,
             headers: [{"x-csrf-token", csrf}, {"accept", "application/json"}]
           ] ++ opts
         ) do
      {:ok, response} -> {keep(jar, @ledger, response), {response.status, response.body}}
      {:error, exception} -> flunk("#{path}: #{inspect(reason(exception))}")
    end
  end

  defp record_entry(jar) do
    entry = %{entry_id: "entry-#{System.unique_integer([:positive])}", amount: 100}
    page_command(jar, "/session/api/commands/ledger.record_entry", entry)
  end

  # ledger's call to journal as the person, with the credential EHOS issues them for journal; with
  # `at: :self`, that credential sent to ledger's own API instead.
  defp journal_command(jar, opts \\ []) do
    query = if opts[:at] == :self, do: "?at=self", else: ""
    entry = %{entry_id: "entry-#{System.unique_integer([:positive])}", amount: 100}

    page_command(
      jar,
      "/session/applications/journal/commands/ledger.record_entry" <> query,
      entry
    )
  end

  @tag evidence: "FM-21"
  test "a person with no role in ledger is refused at EHOS, and the refusal is recorded",
       context do
    nobody = person(context, [])

    # Matched apart from the jar, which a signed-in result would print.
    case sign_in_to_ledger(nobody.jar) do
      {:refused, status} -> assert status == 403
      {:signed_in, _jar} -> flunk("a person with no role was signed in to ledger")
    end

    assert "no_role" in governance_eval!(@script, @marker,
             action: "refusals",
             email: nobody.email
           )
  end

  @tag evidence: "D-70"
  test "ledger's pages get journal's credential only once journal's side agreed, and each " <>
         "application refuses the other's credential",
       context do
    clerk = person(context, ["ledger.clerk", "journal.clerk"])
    on_exit(fn -> decide("withdraw", context) end)

    # Before journal's side agrees, EHOS refuses the person a credential there. ledger remembers a
    # refusal for ten minutes, so this session is not used again.
    early = signed_in!(clerk.jar)
    {_jar, answer} = journal_command(early)
    assert {403, %{"error" => "credential_refused"}} = answer

    assert %{"agreed" => _id} = decide("agree", context)
    jar = signed_in!(clerk.jar)

    # journal verifies the credential, and its engine decides the command: the person is a clerk
    # of journal, not of the image's `ledger.record_entry` (see the module's comment).
    {jar, answer} = journal_command(jar)
    assert {403, %{"refused" => "missing_capability"}} = answer

    # journal's credential is refused by ledger, which it was not issued for.
    {jar, answer} = journal_command(jar, at: :self)
    assert {401, _refused} = answer

    # ledger's own credential still serves ledger.
    {_jar, answer} = record_entry(jar)
    # The image's contract has an id since ehos-ledger#9, which its events' types carry.
    assert {200, %{"events" => [%{"type" => "ledger.entries.recorded"}]}} = answer
  end

  # D-112's grant through an application, against EHOS itself: ledger's page exchanges the clerk's
  # credential and calls EHOS's grant routes. This installation sends no mail, so a grant the rule
  # allows is refused before anyone is invited (#773); EHOS's own tests show a grant that invites
  # (test/ehos_web/grant_api_test.exs). A revocation needs no mail.
  @tag evidence: "D-112"
  test "a clerk grants and revokes an auditor through ledger's pages, under ledger's rule, and " <>
         "each is recorded, the revocation naming the rule",
       context do
    clerk = person(context, ["ledger.clerk"])
    auditor = person(context, ["ledger.auditor"])
    newcomer = "newcomer-#{System.unique_integer([:positive])}@sign-in.test"
    jar = signed_in!(clerk.jar)

    {jar, answer} =
      page_request(jar, :post, "/session/grants",
        json: %{email: newcomer, role: "ledger.auditor", name: "Newcomer"}
      )

    assert {409, %{"error" => "mail_required"}} = answer

    # The clerk's rule names the auditor's role, not their own.
    {jar, answer} =
      page_request(jar, :post, "/session/grants", json: %{email: newcomer, role: "ledger.clerk"})

    assert {403, %{"error" => "beyond_rule"}} = answer

    # The auditor's role an administrator bound is taken back under the rule, whoever bound it.
    [binding] = auditor.bindings

    {jar, answer} =
      page_request(jar, :delete, "/session/grants/#{auditor.id}/ledger.auditor", [])

    assert {200, %{"role_binding_id" => ^binding, "role" => "ledger.auditor"}} = answer

    # Gone: revoking again finds no binding.
    {_jar, answer} =
      page_request(jar, :delete, "/session/grants/#{auditor.id}/ledger.auditor", [])

    assert {404, %{"error" => "not_found"}} = answer

    assert [
             %{
               "action" => "role_binding.grant",
               "outcome" => "refused",
               "reason" => "mail_required"
             },
             %{
               "action" => "role_binding.grant",
               "outcome" => "refused",
               "reason" => "beyond_rule"
             },
             %{
               "action" => "role_binding.revoke",
               "outcome" => "allowed",
               "role" => "ledger.auditor",
               "rule" => "ledger.clerk"
             },
             %{"action" => "role_binding.revoke", "outcome" => "refused", "reason" => "not_found"}
           ] = governance_eval!(@script, @marker, action: "grants", email: clerk.email)
  end

  @tag evidence: "FM-20"
  test "a session renews past its credential's lifetime, a removed binding stops the person " <>
         "within it, and while EHOS is stopped decided credentials serve and none renews",
       context do
    keeps = person(context, ["ledger.clerk"])
    loses = person(context, ["ledger.clerk"])
    idle = person(context, ["ledger.clerk"])

    keeps_jar = signed_in!(keeps.jar)
    loses_jar = signed_in!(loses.jar)
    idle_jar = signed_in!(idle.jar)
    signed_in_at = System.monotonic_time(:second)

    {keeps_jar, answer} = record_entry(keeps_jar)
    assert {200, _events} = answer
    {loses_jar, answer} = record_entry(loses_jar)
    assert {200, _events} = answer

    # The binding goes while the session lives; its credential still holds until it expires.
    assert [_unbound] =
             governance_eval!(@script, @marker, action: "unbind", binding_ids: loses.bindings)

    # Past the credential's lifetime, with a margin for the clocks of ledger's pod and this machine.
    wait = @lifetime + 15 - (System.monotonic_time(:second) - signed_in_at)
    if wait > 0, do: Process.sleep(:timer.seconds(wait))

    # Renewed through EHOS with the session's refresh token: the command is decided as the person.
    {keeps_jar, answer} = record_entry(keeps_jar)
    assert {200, %{"events" => [_recorded]}} = answer

    # The person without the binding is refused a new credential, so ledger ends the session
    # (FM-20): a page's command is refused, not decided.
    {_jar, answer} = record_entry(loses_jar)
    assert {401, _refused} = answer

    # The governance plane stopped (FM-19, docs/architecture/evidence/when-something-breaks.md).
    # Put back however the test ends, registered before anything is scaled.
    replicas =
      case kubectl!(["get", "-o", "jsonpath={.spec.replicas}" | @governance])
           |> last_line()
           |> Integer.parse() do
        {count, ""} when count > 0 -> count
        _unread -> 1
      end

    on_exit(fn ->
      kubectl!(["scale", "--replicas=#{replicas}" | @governance])
      kubectl!(["rollout", "status", "--timeout=5m" | @governance])
    end)

    kubectl!(["scale", "--replicas=0" | @governance])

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
    # plane ends its own TLS (D-117), a renewal at EHOS then reaches no one.
    Enum.find_value(1..30, fn _second ->
      case token_request() do
        {:error, %Req.TransportError{}} ->
          true

        _other ->
          Process.sleep(1_000)
          nil
      end
    end) || flunk("EHOS's token endpoint still answered")

    # The credential renewed above is still in force: ledger decides with it, with no call to EHOS.
    {_jar, answer} = record_entry(keeps_jar)
    assert {200, %{"events" => [_recorded]}} = answer

    # The session untouched since signing in holds an expired credential, which cannot be renewed:
    # ledger answers that signing in is unavailable, and decides nothing.
    {_jar, answer} = record_entry(idle_jar)
    assert {503, _unavailable} = answer
  end

  # A renewal as a client would send one; with no client assertion it is never granted, and while
  # the governance plane is stopped it reaches no one.
  defp token_request do
    at(Cluster.host(), "/oauth/token",
      method: :post,
      headers: [{"content-type", "application/x-www-form-urlencoded"}],
      body: URI.encode_query(%{"grant_type" => "refresh_token", "refresh_token" => "none"})
    )
  end
end
