defmodule Ehos.Cluster.SessionRoleLoadTest do
  # D-171's bound for a session's role, on the local cluster: EhosSessions written at once each
  # get a role that signs in, and how long each took, from its object to its first sign-in, is
  # printed on lines that start `[session-3c]`, measurements for the step's issue (#1590).
  #
  # In the tier `cluster_load` (D-183): it measures the operator and the instance under a load of
  # 50 sessions at once. Split from session_role_test.exs, which keeps one session's life and the
  # rules that hold its shape. What the module makes is Ehos.ClusterSessionRoles's: an environment,
  # a deployment bound to `shared`, and a client pod in ehos-data from which each role signs in,
  # over TLS, through the instance's read-write Service, its password on stdin.
  #
  # Not async: what it measures is the load it makes, which other modules' work beside it would
  # change.
  use Ehos.ClusterCase, async: false, tier: :cluster_load

  import Ehos.ClusterSessionRoles

  @moduletag evidence: "D-171"
  @moduletag timeout: :timer.minutes(15)

  @data Ehos.ClusterSessionRoles.data_namespace()
  @instance Ehos.ClusterSessionRoles.instance()
  @label Ehos.ClusterSessionRoles.label()
  @application Ehos.ClusterSessionRoles.connection_name()
  @at_once 50

  # Signs in once per line of stdin after the first two (`<host>` and `<seconds>`), each line
  # `<role> <password>`, all at once, each until it succeeds or the seconds pass, and prints per
  # role `ok <role> <epoch ms> <attempts>` or `timeout <role> <epoch ms> <attempts> <last error>`.
  @sign_in_script """
  read -r host
  read -r seconds
  deadline=$(( $(date +%s) + seconds ))
  while read -r name password; do
    [ -z "$name" ] && continue
    (
      n=0
      while :; do
        n=$((n + 1))
        if err=$(PGPASSWORD="$password" PGCONNECT_TIMEOUT=5 psql -X -w \
            "host=$host user=$name dbname=apps sslmode=require application_name=#{@application}" \
            -tAc 'SELECT 1' 2>&1 >/dev/null </dev/null); then
          echo "ok $name $(date +%s%3N) $n"
          break
        fi
        if [ "$(date +%s)" -gt "$deadline" ]; then
          echo "timeout $name $(date +%s%3N) $n $(echo "$err" | tr '\\n' ' ')"
          break
        fi
        if [ "$n" -lt 20 ]; then sleep 0.1; else sleep 0.5; fi
      done
    ) </dev/null &
  done
  wait
  """

  setup_all do
    set_up!()
  end

  # D-171's bound: a session opens within 2 seconds. The time from each EhosSession to its role's
  # first sign-in, for sessions written at once, is recorded on #1590; the user decides the bound
  # with these numbers, so the test fails only when a session never signs in.
  test "sessions written at once each sign in, and how long each took is recorded", context do
    sessions = for n <- 1..@at_once, do: session(context, level(n), in_seconds(1800))
    # The roles a module before this one ended are dropped first, so they are not timed (#1624).
    settled = await_roles_settled(@instance, 300)

    started = os_now()
    create!(Enum.map(sessions, & &1.object), context.dir)
    signed = sign_in_batch(context, sessions, 90)

    times =
      for session <- sessions, %{ok?: true, at: at} <- [signed[session.role]], do: at - started

    refused_slot =
      Enum.count(signed, fn {_name, result} -> result.error =~ "remaining connection slots" end)

    report(
      "at once",
      "#{@at_once} EhosSessions to the first sign-in, ms: #{summary(times)}; past 2 s: " <>
        "#{Enum.count(times, &(&1 > 2_000))}; never signed in: #{@at_once - length(times)}; " <>
        "refused a connection slot: #{refused_slot}; #{settled} s for #{@instance}'s roles " <>
        "to settle before"
    )

    touched =
      kubectl!([
        "-n",
        @data,
        "get",
        "databaserole",
        "-l",
        "ehos.empowered.house/schema=#{context.schema}",
        "-o",
        ~s|jsonpath={range .items[*]}{.metadata.annotations.ehos\\.empowered\\.house/touched}{"\\n"}{end}|
      ])
      |> String.split("\n", trim: true)
      |> Enum.frequencies()

    report("at once", "the operator's touches per role (count: roles): #{inspect(touched)}")

    assert length(times) == @at_once,
           "#{@at_once - length(times)} sessions never signed in: " <>
             inspect(for {name, %{ok?: false} = r} <- signed, do: {name, r.error})

    kubectl([
      "-n",
      namespace(),
      "delete",
      "ehossession",
      "-l",
      "#{@label}=#{context.suffix}",
      "--wait=false"
    ])
  end

  defp level(n), do: if(rem(n, 2) == 0, do: "write", else: "read")

  defp sign_in_batch(context, sessions, seconds) do
    input =
      Enum.join(
        ["#{@instance}-rw", Integer.to_string(seconds)] ++
          Enum.map(sessions, fn %{login: {name, password}} -> "#{name} #{password}" end),
        "\n"
      ) <> "\n"

    {output, _status} = in_pod(context.client, @sign_in_script, input)

    for line <- String.split(output, "\n", trim: true),
        [kind, name, at, attempts | rest] <- [String.split(line, " ")],
        kind in ["ok", "timeout"],
        into: %{} do
      {name,
       %{
         ok?: kind == "ok",
         at: String.to_integer(at),
         attempts: String.to_integer(attempts),
         error: Enum.join(rest, " ")
       }}
    end
  end

  defp summary([]), do: "none"

  defp summary(values) do
    sorted = Enum.sort(values)
    at = fn q -> Enum.at(sorted, min(length(sorted) - 1, trunc(q * length(sorted)))) end

    "n=#{length(sorted)} min=#{List.first(sorted)} median=#{at.(0.5)} p90=#{at.(0.9)} " <>
      "max=#{List.last(sorted)}"
  end
end
