defmodule Ehos.Cluster.NatsStreamsTest do
  # D-206 (#1954): the operator makes an environment's streams and durable consumers on the chart's
  # NATS server from what its deployments carry, removes a consumer whose grant is dropped, and
  # makes a stream the server lost again, recording whose it was. What the account holds is read
  # as a user of it, from the operator's own container.
  #
  # Async: its environment and deployments are its own, written to the cluster rather than made
  # through the governance plane, and EHOS's image stands in for both applications: only their
  # objects matter here, not what their pods run.
  use Ehos.ClusterCase, async: true

  alias Ehos.Operator.Nats.Streams

  @moduletag :tmp_dir
  @moduletag evidence: "D-206"
  @moduletag timeout: :timer.minutes(10)

  @invoices "billing.invoice_issued.v1"
  @ledger "office.ledger:inbox:invoices"

  # Run in the operator's container with `bin/ehos eval`, as the operator: as a user of the account
  # of the environment whose uid is ENVIRONMENT_UID, it prints each stream with its consumers, or
  # deletes every stream first when ACTION is `empty`, as a lost store leaves the account.
  @account """
  {:ok, _apps} = Application.ensure_all_started(:gnat)
  {:ok, conn} = Ehos.Cluster.Client.current().connect(:service_account)
  namespace = System.fetch_env!("BONNY_POD_NAMESPACE")
  {:ok, settings} = Ehos.Operator.Nats.Settings.from_env(System.get_env())
  {:ok, keys} = Ehos.Operator.Nats.Keys.read(conn, namespace)
  {:ok, ca} = Ehos.Operator.Nats.ca(conn, namespace)
  account = Ehos.Operator.Nats.Keys.account(keys, "ENVIRONMENT_UID")
  alias Ehos.Operator.Nats.JetStream

  JetStream.as_account(settings, ca, account, DateTime.utc_now(), "cluster-test", fn connection ->
    {:ok, streams} = JetStream.stream_names(connection)
    if "ACTION" == "empty", do: Enum.each(streams, &(:ok = JetStream.delete_stream(connection, &1)))
    {:ok, streams} = JetStream.stream_names(connection)

    held =
      Enum.map_join(Enum.sort(streams), ";", fn stream ->
        {:ok, consumers} = JetStream.consumer_names(connection, stream)
        stream <> "=" <> Enum.join(Enum.sort(consumers), ",")
      end)

    IO.puts("NATS_STREAMS " <> held)
  end)
  """

  setup_all do
    dir = Path.join(System.tmp_dir!(), "ehos-nats-streams-#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    environment = "cluster-test-streams-#{System.unique_integer([:positive])}"
    governance = service_account("governance")

    kubectl!([
      "--as",
      governance,
      "-n",
      namespace(),
      "apply",
      "-f",
      write!(environment(environment), dir)
    ])

    on_exit(fn ->
      for application <- ["billing", "office"] do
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
      condition(environment, "EventsAccount") == "True"
    end)

    image = ehos_image()

    for {application, events} <- [
          {"billing", %{"publishes" => [%{"name" => @invoices, "fields" => ["invoice_id"]}]}},
          {"office", %{"subscribes" => [%{"name" => @invoices, "consumers" => [@ledger]}]}}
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

    %{
      environment: environment,
      uid: uid(environment),
      governance: governance,
      image: image,
      dir: dir
    }
  end

  test "an environment's streams and consumers follow what is in force, and come back after the server loses them",
       c do
    consumer = Streams.consumer_name("office", @invoices, @ledger)

    await("billing's stream and office's consumer were not made", 180, fn ->
      held(c.uid) == "NATS_STREAMS billing=#{consumer}"
    end)

    assert recorded(c.environment, "eventsStreams") == ~s(["billing"])

    # The version in force no longer subscribes.
    kubectl!([
      "--as",
      c.governance,
      "-n",
      namespace(),
      "apply",
      "-f",
      write!(deployment("office", c.environment, c.image, %{}), c.dir)
    ])

    await("office's consumer was not removed with its grant", 180, fn ->
      held(c.uid) == "NATS_STREAMS billing="
    end)

    # The operator's next pass may make it again before this answers.
    _held = held(c.uid, "empty")

    await("billing's lost stream was not made again", 180, fn ->
      held(c.uid) == "NATS_STREAMS billing=" and
        recorded(c.environment, "eventsStreamsLost") =~ ~s("stream":"billing")
    end)
  end

  defp held(uid, action \\ "list") do
    script =
      @account
      |> String.replace("ENVIRONMENT_UID", uid)
      |> String.replace("ACTION", action)

    ["--namespace", namespace(), "exec", "deploy/ehos-operator", "--container", "operator"]
    |> Kernel.++(["--", "/app/bin/ehos", "eval", script])
    |> kubectl_stdout!()
    |> last_line()
  end

  defp recorded(environment, field), do: get(environment, "{.status.#{field}}")

  defp condition(environment, type),
    do: get(environment, ~s|{.status.conditions[?(@.type=="#{type}")].status}|)

  defp uid(environment), do: get(environment, "{.metadata.uid}")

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
