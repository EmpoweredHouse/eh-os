defmodule Ehos.Cluster.DeploymentDefinitionTest do
  # D-54, D-55: EhosDeployment's definition holds a deployment to its own application and
  # environment, whoever writes it: the API server refuses a schema not theirs, an object not named
  # after them, a binding, an application or an environment that changes, and a workload the
  # operator could not make: an image by tag, no health, the health port served, a migration with
  # no schema, an entry whose name no Service can carry, or a signIn it could not serve.
  use Ehos.ClusterCase, async: true

  @moduletag :tmp_dir
  @moduletag evidence: "D-54"

  defp deployment(application, environment, name, data) do
    %{
      "apiVersion" => "ehos.empowered.house/v1alpha1",
      "kind" => "EhosDeployment",
      "metadata" => %{"name" => name},
      "spec" =>
        %{
          "application" => application,
          "environment" => environment,
          "image" => "ghcr.io/empoweredhouse/#{application}@sha256:" <> String.duplicate("a", 64),
          "serves" => [%{"name" => "web", "port" => 4000, "public" => true}],
          "health" => %{"port" => 4001, "ready" => "/health/ready", "live" => "/health/live"}
        }
        |> then(&if(data, do: Map.put(&1, "data", data), else: &1))
    }
  end

  # #2181: the governance plane writes a deployment with a server-side apply, which drops a list of
  # type set once it is empty. A required list that a new version empties stays, as an empty list.
  @tag evidence: "D-69"
  test "a new version that empties signIn's applications or an event's fields is admitted", %{
    tmp_dir: dir
  } do
    application = "em#{System.unique_integer([:positive])}"
    name = "#{application}-nowhere"
    event = "#{application}.invoice_issued.v1"

    version = fn applications, fields ->
      application
      |> deployment("nowhere", name, nil)
      |> put_in(["spec", "signIn"], %{"applications" => applications})
      |> put_in(["spec", "publishes"], [%{"name" => event, "fields" => fields}])
    end

    apply = fn manifest ->
      as_governance("apply", manifest, dir, [
        "--server-side",
        "--field-manager=ehos-governance",
        "--force-conflicts"
      ])
    end

    # Its environment does not exist, so the operator provisions nothing for it.
    {output, status} = apply.(version.(["ledger"], ["invoice_id"]))
    assert status == 0, output

    on_exit(fn ->
      kubectl(["-n", namespace(), "delete", "ehosdeployment", name, "--wait=false"])
    end)

    {output, status} = apply.(version.([], []))
    assert status == 0, output

    assert kubectl_stdout!([
             "-n",
             namespace(),
             "get",
             "ehosdeployment",
             name,
             "-o",
             "jsonpath={.spec.signIn.applications} {.spec.publishes[0].fields}"
           ]) == "[] []"
  end

  @tag evidence: "D-55"
  test "a workload the operator could not make is refused", %{tmp_dir: dir} do
    # Not ledger in production: the first deployment test leaves that one in the cluster, and a
    # dry run of a create would find it there.
    ok = deployment("billing", "production", "billing-production", nil)
    long = String.duplicate("a", 60)

    for {change, why, message} <- [
          {&put_in(&1, ["spec", "image"], "ghcr.io/empoweredhouse/ledger:1"), "an image by tag",
           "spec.image"},
          {&update_in(&1, ["spec"], fn spec -> Map.delete(spec, "health") end), "no health",
           "health"},
          {&put_in(&1, ["spec", "serves"], [%{"name" => "web", "port" => 4001, "public" => true}]),
           "the health port served", "health port"},
          {&put_in(&1, ["spec", "serves"], [
             %{"name" => "web", "port" => 4000, "public" => true},
             %{"name" => "api", "port" => 4000, "public" => false}
           ]), "two entries on one port", "a port of its own"},
          {&put_in(&1, ["spec", "migrate"], ["/app/bin/migrate"]), "a migration with no schema",
           "needs spec.data"},
          {fn manifest ->
             manifest
             |> put_in(["metadata", "name"], "#{long}-production")
             |> put_in(["spec", "application"], long)
             |> put_in(["spec", "serves"], [
               %{"name" => "admin", "port" => 4000, "public" => true}
             ])
           end, "an entry whose name is longer than 63", "at most 63 characters"},
          # D-69: sign-in returns to the public entry web, and names other applications, once each.
          {fn manifest ->
             manifest
             |> put_in(["spec", "signIn"], %{"applications" => []})
             |> put_in(["spec", "serves"], [%{"name" => "web", "port" => 4000, "public" => false}])
           end, "signIn without a public web", "needs a public entry web"},
          {&put_in(&1, ["spec", "signIn"], %{"applications" => ["ledger", "ledger"]}),
           "signIn naming an application twice", "each other application once"},
          {&put_in(&1, ["spec", "signIn"], %{"applications" => ["billing"]}),
           "signIn naming its own application", "other applications"}
        ] do
      assert refused(as_governance("create", change.(ok), dir, ["--dry-run=server"]), why) =~
               message
    end

    assert {_output, 0} = as_governance("create", ok, dir, ["--dry-run=server"])

    # D-69: signIn naming others, and, as sign_in: {} is written, naming none.
    for applications <- [["ledger"], []] do
      signing_in = put_in(ok, ["spec", "signIn"], %{"applications" => applications})
      assert {_output, 0} = as_governance("create", signing_in, dir, ["--dry-run=server"])
    end
  end

  defp as_governance(verb, manifest, dir, opts \\ []) do
    kubectl(
      ["--as", service_account("governance"), "-n", namespace(), verb] ++
        opts ++ ["-f", write!(manifest, dir)]
    )
  end

  # The operator writes the object it was just given (its finalizer, its status), and a replace
  # sent meanwhile is refused as a conflict before admission sees it: asked again until the answer
  # is admission's.
  defp replaced(manifest, dir, attempts \\ 10) do
    case as_governance("replace", manifest, dir) do
      {output, status} when status != 0 and attempts > 1 ->
        if output =~ "the object has been modified" do
          Process.sleep(500)
          replaced(manifest, dir, attempts - 1)
        else
          {output, status}
        end

      result ->
        result
    end
  end

  defp refused(result, why) do
    {output, status} = result
    assert status != 0, "#{why} was admitted"
    output
  end

  # D-135: the hosts outside the installation are held to what ehos.yaml/v5 holds them to, the CEL
  # rule on reserved names included, which only the API server compiles.
  @tag evidence: "D-135"
  test "hosts outside the installation the governance plane would refuse are refused", %{
    tmp_dir: dir
  } do
    ok =
      "billing"
      |> deployment("production", "billing-production", nil)
      |> put_in(["spec", "egress"], [
        %{"host" => "registry.example.org", "port" => 443},
        %{"host" => "registry.example.org", "port" => 8443}
      ])

    assert {_output, 0} = as_governance("create", ok, dir, ["--dry-run=server"])

    host = fn host -> put_in(ok, ["spec", "egress"], [%{"host" => host, "port" => 443}]) end

    for {manifest, why, message} <- [
          {host.("kubernetes.default.svc.cluster.local"), "a name under local",
           "only a network inside answers"},
          {host.("metadata.google.internal"), "a name under internal",
           "only a network inside answers"},
          {host.("10.0.0.1"), "an address", "should match"},
          {host.("*.example.org"), "a pattern", "should match"},
          {host.("registry.example.org\n"), "a line break", "should match"},
          {put_in(ok, ["spec", "egress"], [
             %{"host" => "a.example.org", "port" => 443},
             %{"host" => "a.example.org", "port" => 443}
           ]), "a host and port twice", "Duplicate value"},
          {put_in(ok, ["spec", "egress"], [%{"host" => "a.example.org"}]), "no port",
           "Required value"},
          {put_in(
             ok,
             ["spec", "egress"],
             for(i <- 1..33, do: %{"host" => "h#{i}.example.org", "port" => 443})
           ), "33 hosts", "at most 32"}
        ] do
      assert refused(as_governance("create", manifest, dir, ["--dry-run=server"]), why) =~ message
    end
  end

  # D-41, D-206 (#1918): whoever writes the object, an application publishes only under its own
  # name, takes only other applications' events, and only through consumers of its own.
  @tag evidence: "D-41"
  test "events not the application's own to publish or take are refused", %{tmp_dir: dir} do
    ok =
      "billing"
      |> deployment("production", "billing-production", nil)
      |> put_in(["spec", "publishes"], [
        %{"name" => "billing.invoice_issued.v1", "fields" => ["invoice_id"]},
        %{"name" => "billing.invoice_voided.v1", "fields" => []}
      ])
      |> put_in(["spec", "subscribes"], [
        %{
          "name" => "clinic.visit_closed.v1",
          "consumers" => ["billing.invoicing:inbox:visit_closed"]
        }
      ])

    assert {_output, 0} = as_governance("create", ok, dir, ["--dry-run=server"])

    publishing = fn name ->
      put_in(ok, ["spec", "publishes"], [%{"name" => name, "fields" => []}])
    end

    taking = fn name, consumer ->
      put_in(ok, ["spec", "subscribes"], [%{"name" => name, "consumers" => [consumer]}])
    end

    for {manifest, why, message} <- [
          {publishing.("clinic.visit_closed.v1"), "another application's event",
           "under the application's own name"},
          {publishing.("billing.invoice_issued"), "a name without a version", "should match"},
          {taking.("billing.invoice_issued.v1", "billing.invoicing:inbox:issued"),
           "its own event", "events of other applications"},
          {taking.("clinic.visit_closed.v1", "clinic.records:inbox:visit_closed"),
           "another application's consumer", "events of other applications"},
          {ok
           |> put_in(["spec", "kind"], "service")
           |> put_in(["spec", "serves"], [%{"name" => "web", "port" => 4000, "public" => false}]),
           "a utility service's events", "A utility service has no spec.publishes"}
        ] do
      assert refused(as_governance("create", manifest, dir, ["--dry-run=server"]), why) =~ message
    end
  end

  # D-226: the operator makes a durable consumer again only for a later grant, so a write that
  # moves a consumer's time earlier is refused; a later one, an item added, or one removed and
  # added again is admitted.
  @tag evidence: "D-226"
  test "a write that moves a grant's time earlier is refused", %{tmp_dir: dir} do
    application = "gr#{System.unique_integer([:positive])}"
    name = "#{application}-nowhere"
    books = "#{application}.books:inbox:issued"
    audit = "#{application}.audit:inbox:issued"

    granted = fn times ->
      application
      |> deployment("nowhere", name, nil)
      |> put_in(["spec", "subscribes"], [
        %{
          "name" => "billing.invoice_issued.v1",
          "consumers" => [audit, books],
          "granted" =>
            for({consumer, since} <- times, do: %{"consumer" => consumer, "since" => since})
        }
      ])
    end

    # Its environment does not exist, so the operator provisions nothing for it.
    assert {_output, 0} =
             as_governance("create", granted.([{books, "2026-12-13T10:00:00Z"}]), dir)

    on_exit(fn ->
      kubectl(["-n", namespace(), "delete", "ehosdeployment", name, "--wait=false"])
    end)

    assert refused(replaced(granted.([{books, "2026-12-13T09:59:59Z"}]), dir), "moved earlier") =~
             "never moves earlier"

    # The pattern and the length both hold a time to whole seconds; either refuses a fraction.
    assert refused(replaced(granted.([{books, "2026-12-13T10:00:00.5Z"}]), dir), "a fraction") =~
             "spec.subscribes[0].granted[0].since"

    for times <- [
          [{books, "2026-12-13T10:00:00Z"}, {audit, "2026-12-13T08:00:00Z"}],
          [{books, "2026-12-13T11:00:00Z"}, {audit, "2026-12-13T08:00:00Z"}],
          [{books, "2026-12-13T11:00:00Z"}],
          [{books, "2026-12-13T11:00:00Z"}, {audit, "2026-12-13T07:00:00Z"}]
        ] do
      assert {_output, 0} = replaced(granted.(times), dir)
    end
  end

  test "a schema other than ehos_<application>_<environment>, or a name other than <application>-<environment>, is refused",
       %{tmp_dir: dir} do
    for {manifest, why} <- [
          {deployment("billing", "production", "billing-production", %{
             "resource" => "shared",
             "schema" => "ehos_payroll_production"
           }), "another application's schema"},
          {deployment("billing", "production", "billing-production", %{
             "resource" => "shared",
             "schema" => "billing_production"
           }), "the schema's form before D-63"},
          {deployment("billing", "production", "payroll-production", nil),
           "a name not the application's and environment's"},
          {deployment("Billing", "production", "Billing-production", nil),
           "an application that is not a DNS label"}
        ] do
      assert refused(as_governance("create", manifest, dir, ["--dry-run=server"]), why) =~
               "Invalid"
    end

    ok =
      deployment("billing", "production-eu", "billing-production-eu", %{
        "resource" => "shared",
        "schema" => "ehos_billing_production_eu"
      })

    assert {_output, 0} = as_governance("create", ok, dir, ["--dry-run=server"])
  end

  test "a binding, once given, does not move, and neither do the application and environment", %{
    tmp_dir: dir
  } do
    suffix = System.unique_integer([:positive])
    application = "def#{suffix}"
    environment = "nowhere"
    name = "#{application}-#{environment}"
    data = %{"resource" => "shared", "schema" => "ehos_#{application}_#{environment}"}

    # Its environment does not exist, so the operator provisions nothing for it.
    assert {_output, 0} =
             as_governance("create", deployment(application, environment, name, data), dir)

    on_exit(fn ->
      kubectl(["-n", namespace(), "delete", "ehosdeployment", name, "--wait=false"])
    end)

    for {changed, why} <- [
          {deployment(application, environment, name, %{data | "resource" => "other"}),
           "a binding moved"},
          {deployment(application, environment, name, nil), "a binding removed"},
          {deployment(application, environment, name, Map.put(data, "reclaim", "delete")),
           "its data asked dropped"}
        ] do
      # A replace, since a server-side apply leaves a field another manager owns.
      assert refused(replaced(changed, dir), why) =~ "does not move"
    end

    # D-170: a later deployment saying its binding's data was ready is admitted.
    ready_app = "dr#{suffix}"
    ready_name = "#{ready_app}-#{environment}"
    ready_data = %{"resource" => "shared", "schema" => "ehos_#{ready_app}_#{environment}"}

    assert {_output, 0} =
             as_governance(
               "create",
               deployment(ready_app, environment, ready_name, ready_data),
               dir
             )

    on_exit(fn ->
      kubectl(["-n", namespace(), "delete", "ehosdeployment", ready_name, "--wait=false"])
    end)

    said = deployment(ready_app, environment, ready_name, Map.put(ready_data, "ready", true))
    assert {_output, 0} = replaced(said, dir)

    # The ambiguous pair: a-b in c and a in b-c share the object's name and the schema's.
    pair = "a#{suffix}"
    shared = "#{pair}-b-c"
    pair_data = %{"resource" => "shared", "schema" => "ehos_#{pair}_b_c"}

    first = deployment("#{pair}-b", "c", shared, pair_data)
    second = deployment(pair, "b-c", shared, pair_data)

    assert {_output, 0} = as_governance("create", first, dir)

    on_exit(fn ->
      kubectl(["-n", namespace(), "delete", "ehosdeployment", shared, "--wait=false"])
    end)

    assert refused(
             as_governance("apply", second, dir, ["--server-side", "--force-conflicts"]),
             "moving between the pair"
           ) =~
             "do not change"
  end
end
