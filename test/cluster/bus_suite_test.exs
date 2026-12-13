defmodule Ehos.Cluster.BusSuiteTest do
  # D-206's and D-210's confirmation of an application's adapter (#1995): `EhosContract.Bus.Suite`,
  # the tests every bus adapter must pass, through `EhosBus`, ehos-tools' adapter of an application
  # to its bus proxy, against the bus proxies the operator runs and the chart's NATS server.
  #
  # Two deployments in a production environment of its own: `bus-suite` publishes a pool of names
  # with the suite's fields, and `bus-suite-reader` is granted each of them for two engine
  # consumers, so the operator makes the stream, the durable consumers and both proxies, with the
  # users it issues them. The suite reaches each proxy through a port forward;
  # `Ehos.ClusterBusSuite` gives the suite's names and consumers pooled ones, and leaves the rest
  # to `EhosBus`.
  #
  # A message comes again after NATS's acknowledgement wait, 30 seconds, so the suite waits 45 for
  # a delivery; a poll lasts 2 seconds, so one left behind by a stopped consumer ends soon.
  # Async with the other modules: its environment, deployments, proxies and pool are its own. Its
  # own tests run one after another, as the suite asks.
  use Ehos.ClusterCase, async: true

  use EhosContract.Bus.Suite, bus: {Ehos.ClusterBusSuite, []}, wait: 45_000

  alias Ehos.ClusterBusSuite
  alias Ehos.Operator.BusProxy

  @moduletag evidence: "D-206"
  @moduletag timeout: :timer.minutes(10)

  @bus "ehos-bus"
  @adapter [wait_ms: 2_000, retry_after: 200]

  setup_all do
    dir = Path.join(System.tmp_dir!(), "ehos-bus-suite-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    environment = "cluster-test-bs-#{System.unique_integer([:positive])}"
    governance = service_account("governance")
    applications = [ClusterBusSuite.publisher(), ClusterBusSuite.reader()]

    kubectl!([
      "--as",
      governance,
      "-n",
      namespace(),
      "apply",
      "-f",
      write!(put_in(environment(environment), ["spec", "type"], "production"), dir)
    ])

    on_exit(fn ->
      for application <- applications do
        kubectl([
          "-n",
          namespace(),
          "delete",
          "ehosdeployment",
          "#{application}-#{environment}",
          "--ignore-not-found",
          "--wait=false"
        ])
      end

      kubectl(["-n", namespace(), "delete", "ehosenvironment", environment, "--wait=false"])
      File.rm_rf!(dir)
    end)

    await("#{environment}'s account was not made", 120, fn ->
      get(environment, ~s|{.status.conditions[?(@.type=="EventsAccount")].status}|) == "True"
    end)

    image = ehos_image()

    for {application, events} <- [
          {ClusterBusSuite.publisher(), %{"publishes" => ClusterBusSuite.publishes()}},
          {ClusterBusSuite.reader(), %{"subscribes" => ClusterBusSuite.subscribes()}}
        ] do
      kubectl!([
        "--as",
        governance,
        "-n",
        namespace(),
        "apply",
        "-f",
        write!(deployment(application, environment, image, events), dir)
      ])
    end

    [publisher, reader] =
      for application <- applications do
        name = BusProxy.name(%{application: application, environment: environment})

        await("#{application}'s bus proxy did not become ready", 240, fn ->
          kubectl([
            "-n",
            @bus,
            "get",
            "deployment",
            name,
            "-o",
            "jsonpath={.status.readyReplicas}"
          ])
          |> then(fn {output, status} -> status == 0 and last_line(output) == "1" end)
        end)

        name
      end

    await("#{ClusterBusSuite.publisher()}'s stream was not made", 180, fn ->
      get(environment, "{.status.eventsStreams}") == ~s(["#{ClusterBusSuite.publisher()}"])
    end)

    start_supervised!(
      {ClusterBusSuite,
       namespace: @bus,
       publisher: publisher,
       reader: reader,
       port: BusProxy.port(),
       forward: &port_forward/4,
       stop: &stop_port_forward/1,
       bus: @adapter}
    )

    # The operator makes the durable consumers in the pass that lists the reader's deployment,
    # which can come after the stream's; until then the reader's proxy answers 503 for each. On a
    # timeout, the environment's status and the proxy's last answer say which side is missing.
    durables_made(environment)

    :ok
  end

  defp durables_made(environment) do
    await("the reader's durable consumers were not made", 180, fn ->
      opts = [url: ClusterBusSuite.url(:reader), wait_ms: 0, max_messages: 1]

      Enum.all?(ClusterBusSuite.durables(), fn {consumer, name} ->
        match?({:ok, _}, EhosBus.ProxyImpl.fetch(consumer, name, opts))
      end)
    end)
  rescue
    error in ExUnit.AssertionError ->
      {consumer, name} = hd(ClusterBusSuite.durables())
      opts = [url: ClusterBusSuite.url(:reader), wait_ms: 0, max_messages: 1]
      answer = EhosBus.ProxyImpl.fetch(consumer, name, opts)

      proxy = BusProxy.name(%{application: ClusterBusSuite.reader(), environment: environment})

      {logs, _status} =
        kubectl(["-n", @bus, "logs", "deployment/#{proxy}", "--tail", "40", "--all-containers"])

      reraise %{
                error
                | message:
                    error.message <>
                      "\nThe first one answered #{inspect(answer)}; the environment's " <>
                      "streams: #{get(environment, "{.status.eventsStreams}")}, conditions: " <>
                      get(environment, "{.status.conditions}") <>
                      "\nThe reader's proxy logged:\n" <> redacted(logs)
              },
              __STACKTRACE__
  end

  defp get(environment, path) do
    kubectl_stdout!([
      "-n",
      namespace(),
      "get",
      "ehosenvironment",
      environment,
      "-o",
      "jsonpath=#{path}"
    ])
  end

  defp ehos_image do
    kubectl!([
      "-n",
      namespace(),
      "get",
      "deployment",
      "ehos-operator",
      "-o",
      "jsonpath={.spec.template.spec.containers[0].image}"
    ])
    |> last_line()
  end

  defp deployment(application, environment, image, events) do
    %{
      "apiVersion" => "#{Ehos.Cluster.group()}/v1alpha1",
      "kind" => "EhosDeployment",
      "metadata" => %{
        "name" => "#{application}-#{environment}",
        "labels" => %{
          Ehos.Cluster.application_label() => application,
          Ehos.Cluster.environment_label() => environment
        }
      },
      "spec" =>
        Map.merge(
          %{
            "application" => application,
            "environment" => environment,
            "image" => image,
            "serves" => [%{"name" => "web", "port" => 4000, "public" => false}],
            "health" => %{"port" => 4001, "ready" => "/health/ready", "live" => "/health/live"}
          },
          events
        )
    }
  end
end
