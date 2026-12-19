defmodule Ehos.Cluster.GovernanceChannelBindingTest do
  # D-240: the governance plane binds its login to its database's TLS connection
  # (SCRAM-SHA-256-PLUS) unless the chart lowers it. The chart's value reaches the governance
  # container as DATABASE_CHANNEL_BINDING, and config/runtime.exs builds the repository's options
  # from it. This test shows that wiring in a real container: from inside the governance plane's
  # own container, with the options its runtime configuration holds, it signs a role in to its own
  # database. The role's password is stored as md5, and a pg_hba line of this test's asks it for an
  # md5 digest, as a server with an old role does, so the server offers no SCRAM-SHA-256-PLUS. At
  # the chart's `require` the login is refused before any password is sent; at `prefer` the same
  # role signs in, so the refusal comes from the binding and not from the role.
  #
  # Sync: it changes the pg_hba of the governance database, which every module reaches.
  use Ehos.ClusterCase, async: false

  @moduletag evidence: "D-240"
  @moduletag timeout: :timer.minutes(4)

  @cluster "ehos-governance-db"
  @role "ehos_md5_probe"
  @hba "hostssl all #{@role} all md5"

  # Runs in the governance container, as a release command does: one connection with the
  # repository's options, as config/runtime.exs built them from the chart's environment, as the
  # probe's role, whose password it reads from stdin. It prints the binding the options hold and
  # what the connection answered, never the options, which hold a password.
  @probe """
  Application.load(:ehos)
  password = String.trim(IO.read(:stdio, :line))
  options = Application.fetch_env!(:ehos, Ehos.Repo)
  url = Ecto.Repo.Supervisor.parse_url(options[:url])
  IO.puts("binding=" <> Atom.to_string(options[:channel_binding]))

  for binding <- [options[:channel_binding], :prefer] do
    answer =
      Postgrex.Protocol.connect(
        types: Postgrex.DefaultTypes,
        hostname: url[:hostname],
        port: url[:port] || 5432,
        database: url[:database],
        username: "#{@role}",
        password: password,
        ssl: options[:ssl],
        channel_binding: binding
      )

    said =
      case answer do
        {:ok, state} ->
          Postgrex.Protocol.disconnect(%RuntimeError{message: "probed"}, state)
          "signed in"

        {:error, %{message: message}} ->
          message
      end

    IO.puts(Atom.to_string(binding) <> "=" <> said)
  end
  """

  setup_all do
    assert pg_hba() == "",
           "The governance database already has pg_hba lines of its own; this test would " <>
             "replace them."

    password = Base.url_encode64(:crypto.strong_rand_bytes(18), padding: false)

    on_exit(fn ->
      kubectl([
        "-n",
        namespace(),
        "patch",
        "cluster",
        @cluster,
        "--type",
        "json",
        "-p",
        removal()
      ])

      psql_in_primary("DROP ROLE IF EXISTS #{@role};")
    end)

    psql_in_primary!("""
    DROP ROLE IF EXISTS #{@role};
    SET password_encryption = 'md5';
    CREATE ROLE #{@role} LOGIN PASSWORD '#{password}';
    """)

    kubectl!([
      "-n",
      namespace(),
      "patch",
      "cluster",
      @cluster,
      "--type",
      "merge",
      "-p",
      JSON.encode!(%{"spec" => %{"postgresql" => %{"pg_hba" => [@hba]}}})
    ])

    await_rule!()
    %{password: password}
  end

  test "the governance plane refuses at the chart's require a database that offers no binding",
       %{password: password} do
    {stdout, stderr, status} =
      kubectl_stdout(
        [
          "--namespace",
          namespace(),
          "exec",
          "-i",
          "deploy/ehos-governance",
          "--container",
          "governance",
          "--",
          "/app/bin/ehos",
          "eval",
          @probe
        ],
        password <> "\n"
      )

    assert status == 0, "The probe exited #{status}:\n#{last_line(stderr)}"

    assert answers(stdout) == %{
             "binding" => "require",
             "require" => "channel binding is required but the server did not use it",
             "prefer" => "signed in"
           }
  end

  defp answers(stdout) do
    for line <- String.split(stdout, "\n"),
        [key, value] <- [String.split(line, "=", parts: 2)],
        key in ["binding", "require", "prefer"],
        into: %{},
        do: {key, value}
  end

  defp pg_hba do
    kubectl!([
      "-n",
      namespace(),
      "get",
      "cluster",
      @cluster,
      "-o",
      "jsonpath={.spec.postgresql.pg_hba}"
    ])
    |> String.trim()
  end

  defp removal,
    do: JSON.encode!([%{"op" => "remove", "path" => "/spec/postgresql/pg_hba"}])

  # CloudNativePG reloads PostgreSQL once it wrote the new pg_hba; the line is in force once the
  # server's view of its file names the role.
  defp await_rule!(deadline \\ System.monotonic_time(:millisecond) + 90_000) do
    sql = "SELECT count(*) FROM pg_hba_file_rules WHERE '#{@role}' = ANY(user_name)"
    in_force(psql_in_primary(sql), System.monotonic_time(:millisecond) > deadline, deadline)
  end

  defp in_force({"1", 0}, _late?, _deadline), do: :ok

  defp in_force({said, _status}, true, _deadline),
    do:
      flunk(
        "The pg_hba line #{inspect(@hba)} was not in force after 90 seconds. The Cluster's " <>
          "pg_hba: #{inspect(pg_hba())}. The server said: #{said}"
      )

  defp in_force(_said, false, deadline) do
    Process.sleep(2_000)
    await_rule!(deadline)
  end

  defp psql_in_primary!(sql) do
    case psql_in_primary(sql) do
      {said, 0} ->
        said

      {said, status} ->
        flunk("psql in the governance database's primary exited #{status}: #{said}")
    end
  end

  # The SQL goes on stdin, so the role's password is in no process's arguments.
  defp psql_in_primary(sql) do
    {stdout, stderr, status} =
      kubectl_stdout(
        ["-n", namespace(), "exec", "-i", primary!(), "-c", "postgres", "--"] ++
          ["psql", "-d", "ehos", "-v", "ON_ERROR_STOP=1", "-tAq"],
        sql
      )

    {if(status == 0, do: String.trim(stdout), else: last_line(stderr)), status}
  end

  defp primary! do
    kubectl!([
      "-n",
      namespace(),
      "get",
      "pods",
      "--selector",
      "cnpg.io/cluster=#{@cluster},cnpg.io/instanceRole=primary",
      "-o",
      "jsonpath={.items[0].metadata.name}"
    ])
    |> last_line()
  end
end
