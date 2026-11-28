defmodule Ehos.Cluster.NatsAccountsTest do
  # D-206 (#1949): the operator makes an environment's NATS account when it makes the environment,
  # with its type's limits, and removes it with the environment. The server's resolver says whether
  # it holds the account, asked through the system account from the operator's own container.
  use Ehos.ClusterCase, async: true

  @moduletag :tmp_dir
  @moduletag evidence: "D-206"
  @moduletag timeout: :timer.minutes(6)

  # Run in the operator's container with `bin/ehos eval`, as the operator: it derives the account of
  # the environment whose uid is ENVIRONMENT_UID, and prints the JetStream storage the server's
  # resolver holds for it, or `none`.
  @lookup """
  {:ok, _apps} = Application.ensure_all_started(:gnat)
  {:ok, conn} = Ehos.Cluster.Client.current().connect(:service_account)
  namespace = System.fetch_env!("BONNY_POD_NAMESPACE")
  {:ok, settings} = Ehos.Operator.Nats.Settings.from_env(System.get_env())
  {:ok, keys} = Ehos.Operator.Nats.Keys.read(conn, namespace)
  {:ok, ca} = Ehos.Operator.Nats.ca(conn, namespace)
  user = Ehos.Operator.Nats.Keys.operator_user(keys, DateTime.utc_now())
  {:ok, gnat} = Gnat.start_link(Ehos.Operator.Nats.connection_settings(settings, ca, user))
  account = Ehos.Operator.Nats.Keys.account(keys, "ENVIRONMENT_UID")
  public = Ehos.Operator.Nats.Nkey.public_key(account)
  subject = "$SYS.REQ.ACCOUNT." <> public <> ".CLAIMS.LOOKUP"
  {:ok, %{body: body}} = Gnat.request(gnat, subject, "", receive_timeout: 5_000)

  case String.split(body, ".") do
    [_header, payload, _signature] ->
      claims = payload |> Base.url_decode64!(padding: false) |> Jason.decode!()
      IO.puts("NATS_ACCOUNT " <> Integer.to_string(claims["nats"]["limits"]["disk_storage"]))

    _none ->
      IO.puts("NATS_ACCOUNT none")
  end
  """

  test "an environment's account is made with the environment, and removed with it", %{
    tmp_dir: dir
  } do
    name = "cluster-test-account-#{System.unique_integer([:positive])}"
    kubectl!(["-n", namespace(), "apply", "-f", write!(environment(name), dir)])

    on_exit(fn ->
      kubectl(["-n", namespace(), "delete", "ehosenvironment", name, "--wait=false"])
    end)

    await("#{name}'s account was not made", 120, fn ->
      condition(name, "EventsAccount") == "True"
    end)

    uid =
      kubectl_stdout!([
        "-n",
        namespace(),
        "get",
        "ehosenvironment",
        name,
        "-o",
        "jsonpath={.metadata.uid}"
      ])

    storage =
      kubectl_stdout!([
        "-n",
        namespace(),
        "get",
        "ehosenvironment",
        name,
        "-o",
        "jsonpath={.status.eventsAccountBytes}"
      ])

    assert lookup(uid) == "NATS_ACCOUNT " <> storage

    kubectl!(["-n", namespace(), "delete", "ehosenvironment", name, "--wait=false"])

    await("#{name}'s account was not removed", 180, fn -> lookup(uid) == "NATS_ACCOUNT none" end)
  end

  defp condition(name, type) do
    kubectl_stdout!([
      "-n",
      namespace(),
      "get",
      "ehosenvironment",
      name,
      "-o",
      ~s|jsonpath={.status.conditions[?(@.type=="#{type}")].status}|
    ])
  end

  defp lookup(uid) do
    ["--namespace", namespace(), "exec", "deploy/ehos-operator", "--container", "operator"]
    |> Kernel.++(["--", "/app/bin/ehos", "eval", String.replace(@lookup, "ENVIRONMENT_UID", uid)])
    |> kubectl_stdout!()
    |> last_line()
  end
end
