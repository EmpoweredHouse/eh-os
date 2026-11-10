defmodule Ehos.Cluster.MappedDomainFlowTest do
  # D-155 (#1446, #1371): a domain of the company's own mapped to an application, end to end, on an
  # installation with public certificates against Pebble, Let's Encrypt's test server, in the
  # cluster. The governance plane and the operator each have tests of their own half; this one runs
  # the two together once: `ledger.client.test` is mapped to ledger's entry `web` in the production
  # environment `signin`, reaches Active with a certificate from Pebble, serves sign-in and
  # sign-out, redirects plain HTTP, withdraws ledger's own address, and is removed in steps, after
  # which sign-in is back at ledger's own address and refused at the domain.
  #
  # DNS stands in for the company's as public_certificates_test.exs's does (`Ehos.ClusterAcme`),
  # and more: Unbound also holds the company's zone `client.test`, where `ledger` is the CNAME to
  # `edge.ehos.localhost` the console shows, and CoreDNS sends that zone to it. The governance
  # plane checks a mapping at the authoritative name servers, with no recursion: a second Unbound
  # is the name server of `client.test`, and of `localhost`, the zone above the console's host,
  # whose SOA and NS records CoreDNS answers itself, since its rule sends every name under the host
  # to Traefik. `edge.ehos.localhost` and the server's address in the chart's records are both
  # Traefik's, where the server's address leads inside the cluster. The governance plane may reach
  # that name server through a rule of the release's own, as it reaches a company's name servers.
  #
  # The test moves the mapping on with the governance server's own checks, in its pod
  # (test/support/cluster/mapped_domain.exs), making each check the mapping waits for due at once.
  #
  # ledger and journal are deployed in `signin` as browser_sign_in_test.exs deploys them
  # (`Ehos.ClusterSignIn`). Each person it signs in is new, and EHOS never deletes one: a cluster
  # keeps them. Like public_certificates_test.exs, it runs after every other cluster test, in the
  # Cluster job's step `mix test --only public_certificates`, and rolls the release back to the
  # revision it found when it ends. ledger's pods then trust Pebble's root until they start again.
  #
  # Run it in CI only: it changes the release, CoreDNS and the people of the cluster it runs on.
  # Nothing here prints a link, a cookie, a code or a credential: a failure message can reach CI's
  # log.
  use ExUnit.Case, async: false

  import Ehos.ClusterCase
  import Ehos.ClusterBrowser, only: [at: 3, csrf!: 2, location: 2, navigate: 3, post_form: 5]

  alias Ehos.ClusterAcme
  alias Ehos.ClusterRelease
  alias Ehos.ClusterSignIn
  alias Ehos.Dev.ServerCheck
  alias EhosPlatform.PublicCertificates

  @moduletag :public_certificates
  @moduletag evidence: "D-155"
  @moduletag timeout: :timer.minutes(40)

  @namespace "ehos-mapped-test"
  @acme_dns_namespace "ehos-acme-dns"
  @addresses "ehos-addresses"
  @host "ehos.localhost"
  @allowed "client.test"
  @domain "ledger.#{@allowed}"
  @edge "edge.#{@host}"
  @addresses_issuer "ehos-acme-addresses"
  @environment ClusterSignIn.environment()
  @canonical "ledger.#{@environment}.#{@host}"
  @script "test/support/cluster/mapped_domain.exs"
  @marker "MAPPED_DOMAIN"
  @sign_in_script "test/support/cluster/browser_sign_in.exs"
  @sign_in_marker "BROWSER_SIGN_IN"

  setup_all do
    ClusterAcme.assert_restore_time!()
    dir = Path.join(System.tmp_dir!(), "ehos-mapped-flow-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    # It holds the release's values, which can hold a credential, and the listener CA's key.
    File.chmod!(dir, 0o700)
    revision = ClusterRelease.revision()
    probe_ns = "ehos-mapped-probe-#{System.unique_integer([:positive])}"

    on_exit(fn -> restore(revision, probe_ns, dir) end)

    require_pull_credential!(ClusterSignIn.images()["ledger"])
    ClusterAcme.await_gone!([@namespace, @acme_dns_namespace])
    # A run stopped before its end leaves the mapping, which the next would find taken.
    %{"forgot" => _forgot} = governance_eval!(@script, @marker, action: "forget", domain: @domain)

    kubectl!(["create", "namespace", @namespace])
    kubectl!(["create", "namespace", probe_ns])
    pebble_ca = ClusterAcme.listener_certificate!(@namespace, dir)
    target = ClusterAcme.installer(@host)
    :ok = PublicCertificates.pull_credential(target, nil)
    {:ok, challenge} = PublicCertificates.acme_dns(target)
    :ok = PublicCertificates.account_keys(target)
    ips = ClusterAcme.services!(@namespace, dir)
    authority = ClusterAcme.authority_service!(@namespace, dir)
    domain_zone = domain_zone(authority)

    ClusterAcme.unbound!(@namespace, ips, %{@host => challenge}, dir, %{@allowed => domain_zone})

    ClusterAcme.authority!(
      @namespace,
      %{@allowed => domain_zone, "localhost" => above_zone(ips.traefik)},
      dir
    )

    ClusterAcme.pebble!(@namespace, ips, dir)
    root = ClusterAcme.root!(@namespace, dir)

    ClusterAcme.coredns!(@namespace, [@host], ips,
      domains: [@allowed],
      above: {"localhost", "ns.#{@allowed}"}
    )

    values =
      ClusterAcme.chart_values(@namespace, pebble_ca, dir) ++
        mapping_values(challenge, ips.traefik)

    {:ok, _accounts} =
      PublicCertificates.issuers(target, fn -> {:ok, ClusterRelease.render!(values, dir)} end)

    ClusterRelease.upgrade!(values)

    await("the console's certificate was not issued by ehos-acme-console", 300, fn ->
      ClusterAcme.console_issued_by?("ehos-acme-console")
    end)

    await("the console did not serve the certificate from ehos-acme-console", 300, fn ->
      match?({:ok, _certificate}, ClusterAcme.handshake(@host, root))
    end)

    # The browser trusts Pebble's root and the installation's CA both: ledger's own address keeps
    # the CA's certificate until cert-manager orders it again from Pebble.
    trust = Path.join(dir, "trust.pem")
    File.write!(trust, File.read!(ca_file()) <> "\n" <> root)

    %{"deployments" => deployments, "environment_id" => environment_id} =
      governance_eval!(@sign_in_script, @sign_in_marker,
        action: "deploy",
        environment: @environment,
        images: ClusterSignIn.images(),
        manifests: ClusterSignIn.manifests()
      )

    for {_name, %{"deployment" => deployment}} <- deployments,
        do: await_deployment(deployment, "active", 600)

    %{
      root: root,
      trust: trust,
      probe_ns: probe_ns,
      environment_id: environment_id,
      application_ids: Map.new(deployments, fn {name, d} -> {name, d["application_id"]} end)
    }
  end

  test "a mapped domain reaches Active, serves sign-in at the domain alone, and is removed in steps",
       context do
    step(1, "#{@domain} mapped to ledger in #{@environment}, its CNAME to #{@edge} in DNS")

    assert %{"mapped" => %{"state" => "waiting_for_dns", "entry" => "web", "removing" => false}} =
             governance_eval!(@script, @marker,
               action: "map",
               domain: @domain,
               application: "ledger",
               environment: @environment
             )

    step(2, "Active through Issuing and Switching, with a certificate from Pebble")

    assert followed(["waiting_for_dns"], &(&1["state"] == "active"), &Map.fetch!(&1, "state")) ==
             ["waiting_for_dns", "issuing", "switching", "active"]

    assert ClusterAcme.secret_issuer(@addresses, "ehos-tls-#{@domain}") == @addresses_issuer
    assert {:ok, _certificate} = ClusterAcme.await_served(@domain, context.root)

    step(3, "sign-in and sign-out at #{@domain}")
    jar = signed_in!(person!(context), @domain, context.trust)
    {jar, answer} = record_entry(jar, @domain, context.trust)
    assert {200, %{"events" => [%{"type" => "ledger.entries.recorded"}]}} = answer
    jar = signed_out!(jar, @domain, context.trust)
    {_jar, answer} = record_entry(jar, @domain, context.trust)
    assert {401, _refused} = answer

    step(4, "plain HTTP to #{@domain} redirected to HTTPS, which sends HSTS")

    assert {:ok, %Req.Response{} = answer} = at(@domain, "/", cacertfile: context.trust)
    assert Req.Response.get_header(answer, "strict-transport-security") == ["max-age=31536000"]
    assert plain_http(context.probe_ns) == {"301", "https://#{@domain}/form?next=1"}

    step(5, "#{@canonical} withdrawn")

    await("#{@canonical} still reached ledger", 120, fn ->
      not reaches_ledger?(@canonical, context.trust)
    end)

    step(6, "the mapping removed through Removing, its steps in order")

    assert %{"mapped" => %{"removing" => true}} =
             governance_eval!(@script, @marker, action: "remove", domain: @domain)

    assert followed(["canonical"], &Map.has_key?(&1, "gone"), &(&1["removal"] || "gone")) ==
             ["canonical", "rollback", "gone"]

    step(7, "sign-in at #{@canonical} again")

    assert {:ok, _certificate} =
             ClusterAcme.await_served(@canonical, context.trust, :timer.minutes(5))

    jar = signed_in!(person!(context), @canonical, context.trust)
    {jar, answer} = record_entry(jar, @canonical, context.trust)
    assert {200, %{"events" => [_recorded]}} = answer

    step(8, "a return address at #{@domain} refused")

    {jar, to_ehos} =
      navigate(jar, "https://#{@canonical}/auth/ehos/sign-in", cacertfile: context.trust)

    assert to_ehos.status == 302
    authorize = URI.parse(location(to_ehos, @canonical))

    query =
      authorize.query
      |> URI.decode_query()
      |> Map.put("redirect_uri", "https://#{@domain}/auth/ehos/callback")
      |> URI.encode_query()

    {_jar, refused} =
      navigate(jar, URI.to_string(%URI{authorize | query: query}), cacertfile: context.trust)

    # The status alone, and whether there is a location: one would hold an authorization code.
    assert refused.status == 400

    if Req.Response.get_header(refused, "location") != [],
      do: flunk("EHOS answered the return address at #{@domain} with a location")
  end

  # The step's line in CI's log, which the issue asks to show each of the eight.
  defp step(number, what), do: IO.puts("Mapped domain, step #{number} of 8: #{what}")

  # The mapping's row after each pass of `mapped_domain.exs`'s `step`, until `done?`, at most ten
  # minutes: what `key` says of each, each once in the order seen, after `seen`. A mapping that
  # fails stops it with cert-manager's reason.
  defp followed(seen, done?, key) do
    deadline = System.monotonic_time(:second) + 600
    follow(done?, key, deadline, seen)
  end

  defp follow(done?, key, deadline, seen) do
    row = governance_eval!(@script, @marker, action: "step", domain: @domain)
    if row["state"] == "failed", do: flunk("#{@domain} failed: #{row["failure"]}")

    seen = if List.last(seen) == key.(row), do: seen, else: seen ++ [key.(row)]

    cond do
      done?.(row) ->
        seen

      System.monotonic_time(:second) > deadline ->
        flunk(
          "#{@domain} stopped after #{inspect(seen)}, its last check #{inspect(row["check"])}"
        )

      true ->
        Process.sleep(2_000)
        follow(done?, key, deadline, seen)
    end
  end

  # A clerk of ledger in `signin`, invited, signed in to EHOS's console with the one-time link, as
  # a browser: their cookie jar.
  defp person!(context) do
    email =
      "mapped-#{System.unique_integer([:positive])}-#{System.os_time(:millisecond)}@sign-in.test"

    # Matched without printing it: the link is a credential.
    {link, token} =
      case governance_eval!(@sign_in_script, @sign_in_marker,
             action: "person",
             email: email,
             roles: ["ledger.clerk"],
             environment_id: context.environment_id,
             application_ids: context.application_ids
           ) do
        %{"sign_in" => "/people/log-in/" <> token = link} -> {link, token}
        _other -> flunk("browser_sign_in.exs printed no sign-in link")
      end

    {jar, page} = navigate(%{}, "https://#{@host}#{link}", cacertfile: context.trust)
    if page.status != 200, do: flunk("the sign-in link's page answered #{page.status}")

    {jar, signed_in} =
      post_form(
        jar,
        @host,
        "/people/log-in?_action=confirmed",
        [{"_csrf_token", csrf!(page, "the sign-in page")}, {"person[token]", token}],
        cacertfile: context.trust
      )

    if signed_in.status != 302, do: flunk("signing in to EHOS answered #{signed_in.status}")
    jar
  end

  # ledger's sign-in at `host`, as a browser makes it: ledger sends it to EHOS, which knows the
  # person from its console session and sends it back to ledger's callback at `host`.
  defp signed_in!(jar, host, trust) do
    {jar, to_ehos} = navigate(jar, "https://#{host}/auth/ehos/sign-in", cacertfile: trust)
    if to_ehos.status != 302, do: flunk("ledger's sign-in at #{host} answered #{to_ehos.status}")

    authorize = location(to_ehos, host)

    if URI.parse(authorize).host != @host,
      do: flunk("ledger's sign-in sent the browser to another host than EHOS")

    {jar, back} = navigate(jar, authorize, cacertfile: trust)
    if back.status != 302, do: flunk("EHOS answered #{back.status} to the sign-in")

    callback = URI.parse(location(back, @host))

    if {callback.host, callback.path} != {host, "/auth/ehos/callback"},
      do:
        flunk("EHOS sent the browser to #{callback.host}#{callback.path}, not #{host}'s callback")

    {jar, home} = navigate(jar, URI.to_string(callback), cacertfile: trust)
    if home.status != 302, do: flunk("ledger's callback at #{host} answered #{home.status}")
    jar
  end

  # ledger's sign-out at `host`: a form posted with the page's CSRF token, which ends the session
  # there and sends the browser to EHOS's end of session, which signs the person out and sends it
  # back to `host`.
  defp signed_out!(jar, host, trust) do
    {jar, page} = navigate(jar, "https://#{host}/", cacertfile: trust)

    {jar, to_ehos} =
      post_form(jar, host, "/auth/ehos/sign-out", [{"_csrf_token", csrf!(page, "ledger's page")}],
        cacertfile: trust
      )

    if to_ehos.status != 302, do: flunk("ledger's sign-out at #{host} answered #{to_ehos.status}")
    end_session = location(to_ehos, host)

    if URI.parse(end_session).host != @host,
      do: flunk("ledger's sign-out sent the browser to another host than EHOS")

    {jar, back} = navigate(jar, end_session, cacertfile: trust)
    if back.status != 302, do: flunk("EHOS's end of session answered #{back.status}")

    assert %URI{host: ^host, path: "/"} = URI.parse(location(back, @host))
    jar
  end

  # A command from ledger's page at `host`, as the page sends one: JSON, with the page's CSRF
  # token. Returns the jar, and the answer's status and decoded body apart from it, so that an
  # assertion on the answer never prints a cookie.
  defp record_entry(jar, host, trust) do
    {jar, page} = navigate(jar, "https://#{host}/", cacertfile: trust)
    if page.status != 200, do: flunk("ledger's page at #{host} answered #{page.status}")

    case at(host, "/session/api/commands/ledger.record_entry",
           jar: jar,
           cacertfile: trust,
           method: :post,
           headers: [
             {"x-csrf-token", csrf!(page, "ledger's page")},
             {"accept", "application/json"}
           ],
           json: %{entry_id: "entry-#{System.unique_integer([:positive])}", amount: 100}
         ) do
      {:ok, response} ->
        {Ehos.ClusterBrowser.keep(jar, host, response), {response.status, response.body}}

      {:error, exception} ->
        flunk("ledger's command at #{host}: #{inspect(exception.__struct__)}")
    end
  end

  # Whether a request to `host` reaches ledger: its sign-in answers with a redirect to EHOS. Once
  # the address is withdrawn, Traefik has no route for it, and serves its own certificate.
  defp reaches_ledger?(host, trust) do
    match?(
      {:ok, %Req.Response{status: 302}},
      at(host, "/auth/ehos/sign-in", cacertfile: trust)
    )
  end

  # A request over plain HTTP to the domain from a pod, whose resolver asks Unbound for it: the
  # status and where it redirects.
  defp plain_http(probe_ns) do
    {0, output} =
      ClusterAcme.curl(probe_ns, "plain-http", nil, [
        "--include",
        "http://#{@domain}/form?next=1"
      ])

    [status | headers] =
      output
      |> String.split(["\r\n", "\n"])
      |> Enum.drop_while(&(not String.starts_with?(&1, "HTTP/")))

    {status |> String.split(" ") |> Enum.at(1), Enum.find_value(headers, &location_value/1)}
  end

  defp location_value(header) do
    case String.split(header, ":", parts: 2) do
      [name, value] -> if String.downcase(name) == "location", do: String.trim(value)
      _other -> nil
    end
  end

  # The company's zone of the allowed domain: the mapping's CNAME, and its name server.
  defp domain_zone(authority) do
    """
    $ORIGIN #{@allowed}.
    @ 3600 IN SOA ns.#{@allowed}. admin.#{@allowed}. 1 3600 600 86400 60
    @ 3600 IN NS ns.#{@allowed}.
    ns 60 IN A #{authority}
    ledger 60 IN CNAME #{@edge}.
    """
  end

  # The zone above the console's host, as its name server answers it: `edge.<host>`, which the
  # wildcard of the company's records gives the server's address.
  defp above_zone(address) do
    """
    $ORIGIN localhost.
    @ 3600 IN SOA ns.#{@allowed}. admin.#{@allowed}. 1 3600 600 86400 60
    @ 3600 IN NS ns.#{@allowed}.
    edge.ehos 60 IN A #{address}
    """
  end

  # The chart's values for a mapping, over public certificates: the records' values, the server's
  # address Traefik's; the allowed domain; and the name server of the test's own, which the
  # governance plane may reach on port 53 as it reaches a company's.
  defp mapping_values(challenge, address) do
    records = %{
      "address" => address,
      "challenge" => challenge,
      "consoleAccount" => "https://#{ClusterAcme.pebble_host(@namespace)}:14000/my-account/1",
      "addressesAccount" => "https://#{ClusterAcme.pebble_host(@namespace)}:14000/my-account/2"
    }

    egress = [
      %{
        "to" => [
          %{
            "namespaceSelector" => %{
              "matchLabels" => %{"kubernetes.io/metadata.name" => @namespace}
            },
            "podSelector" => %{"matchLabels" => %{"app" => "authority"}}
          }
        ],
        "ports" => [%{"port" => 53, "protocol" => "UDP"}, %{"port" => 53, "protocol" => "TCP"}]
      }
    ]

    [
      "--set-json",
      "publicCertificates.records=" <> Jason.encode!(records),
      "--set",
      "environments.domains.allowed={#{@allowed}}",
      "--set-json",
      "governance.egress.extraRules=" <> Jason.encode!(egress)
    ]
  end

  # Every step runs, whichever fails, and the module fails after them with what did, so the cluster
  # is never left on Pebble unsaid. The mapping goes first, while the governance plane runs with
  # what it was made under.
  defp restore(revision, probe_ns, dir) do
    forgot =
      case ServerCheck.governance_eval(&kubectl/1, @script, @marker,
             action: "forget",
             domain: @domain
           ) do
        {:ok, _forgot} -> {"", 0}
        {:error, message} -> {message, 1}
      end

    steps =
      [
        {"the mapping of #{@domain} forgotten", forgot},
        {"helm rollback to revision #{revision}", ClusterRelease.rollback(revision)},
        {"#{probe_ns} removed",
         kubectl(["delete", "namespace", probe_ns, "--wait=false", "--ignore-not-found"])}
      ] ++
        ClusterAcme.coredns_removed(@namespace) ++
        ClusterAcme.accounts_removed(@namespace)

    File.rm_rf!(dir)
    ClusterAcme.assert_restored!(ClusterAcme.failures(steps))

    await("the console's certificate was not issued by ehos-local-ca again", 300, fn ->
      ClusterAcme.console_issued_by?("ehos-local-ca")
    end)
  end
end
