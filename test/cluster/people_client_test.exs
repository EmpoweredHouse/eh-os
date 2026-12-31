defmodule Ehos.Cluster.PeopleClientTest do
  # The judge of docs/plans/an-application-s-own-people.md (#3098): the released parts together, in
  # the order a company does it (D-259). A people manager agrees with the released ehosctl; ledger's
  # workload asks through the released client, `ehos_contract_auth` (test/apps/people_client); a role
  # is taken away; the manager withdraws. people_directory_test.exs asks the same with requests of
  # its own, where each status and code shows.
  #
  # The client runs on this machine, with the workload's own client id and key, and reaches EHOS at
  # its address through the ingress, as ehosctl does: what the pod's network allows is not shown here
  # (D-81's own tests show it).
  #
  # What it needs: ehosctl's release (Ehos.Ehosctl), this machine resolving ehos.localhost to
  # 127.0.0.1, the pull credential ehos-ledger's image needs, and Hex and GitHub, for the client's
  # locked dependencies.
  #
  # Not async: deploying takes a while. Nothing it prints holds a credential, a key, a password, a
  # name or an email: a failure message reaches CI's log.
  use Ehos.ClusterCase, async: false, tier: :cluster_full

  import Ehos.ClusterPeople, only: [decide: 2, decide: 3, deploy!: 2, eval!: 2]
  import Ehos.Ehosctl, only: [binary!: 0, json!: 2, login!: 3, terminal!: 3]

  alias Ehos.Dev.Cluster

  @moduletag timeout: :timer.minutes(25)
  @moduletag evidence: "D-259"

  @client Path.expand("test/apps/people_client")
  @environment "own-people"
  @record "ledger.record_entry"
  @not_agreed %{"error" => "not_agreed"}

  setup_all do
    case :inet.getaddr(String.to_charlist(Cluster.host()), :inet) do
      {:ok, {127, 0, 0, 1}} -> :ok
      other -> flunk("#{Cluster.host()} resolves to #{inspect(other)}, not 127.0.0.1")
    end

    # In the repository rather than a shared temporary directory, the user's alone, since it holds
    # the manager's sign-in and the workload's key; removed with them.
    root = Path.expand("_build/cluster-tests/people-client-#{System.unique_integer([:positive])}")
    File.mkdir_p!(root)
    File.chmod!(root, 0o700)
    on_exit(fn -> File.rm_rf!(root) end)

    compiled!()
    own = deploy!(@environment, %{"list" => "application", "capabilities" => "check"})
    on_exit(fn -> decide("withdraw", own) end)

    run = System.system_time(:millisecond)
    people = decide("own_people", own, run: run)

    # Matched without printing it: what does not match would show the password in CI's log.
    manager =
      case eval!("manager", run: run) do
        %{"email" => _, "password" => _, "binding_id" => _} = manager -> manager
        other -> flunk("the script printed #{inspect(Map.keys(other))}, not a manager")
      end

    # A cluster that is kept does not gather an administrator from each run.
    on_exit(fn -> eval!("unbind", binding_id: manager["binding_id"]) end)

    terminal = terminal!(root, "manager", binary!())
    _signed_in = login!(terminal, "https://#{Cluster.host()}", manager)

    key_file = Path.join(root, "client.jwk")
    File.write!(key_file, Jason.encode!(own.key))
    File.chmod!(key_file, 0o600)

    %{own: own, run: run, people: people, terminal: terminal, key_file: key_file}
  end

  test "ehosctl agrees, the client asks, a role is taken away and ehosctl withdraws", context do
    %{"clerk" => clerk, "auditor" => auditor, "stranger" => stranger} = context.people
    [clerk_id, auditor_id, stranger_id] = Enum.map([clerk, auditor, stranger], & &1["id"])
    both = Enum.sort([clerk_id, auditor_id])

    # Nobody agreed yet: each answer is an error, never an empty list or a "no".
    assert %{"directory" => "EhosContract.Auth.People"} = before = ask!(context)

    assert Map.take(before, ~w(application company holders check person)) ==
             Map.new(~w(application company holders check person), &{&1, @not_agreed})

    # Its own people alone.
    ehosctl!(context, ["agree", "ledger", "--env", @environment, "--list", "application"])
    listed = ask!(context)

    assert listed["application"] == %{"ids" => both}
    assert listed["pages"] |> Enum.flat_map(& &1["ids"]) |> Enum.sort() == both
    assert length(listed["pages"]) == 2
    assert listed["company"] == @not_agreed
    assert listed["holders"] == @not_agreed
    assert listed["check"] == @not_agreed

    # And the check.
    ehosctl!(
      context,
      ["agree", "ledger", "--env", @environment, "--list", "application"] ++
        ["--capabilities", "check"]
    )

    # Given neither part, ehosctl changes neither.
    assert %{"list" => "application", "capabilities" => "check"} =
             ehosctl!(context, ["agree", "ledger", "--env", @environment])

    checked = ask!(context)

    assert checked["holders"] == %{"ids" => [clerk_id]}

    assert checked["check"] == %{
             "holds" => %{clerk_id => true, auditor_id => false, stranger_id => false}
           }

    assert checked["company"] == @not_agreed

    # The clerk's role is taken away: off the next list and a "no" in the next check, and a record
    # that names them still finds a name.
    assert %{"unbound" => _id} =
             decide("unbind", context.own, binding_id: clerk["binding_id"])

    after_role = ask!(context)

    assert after_role["application"] == %{"ids" => [auditor_id]}
    assert after_role["holders"] == %{"ids" => []}
    assert after_role["check"]["holds"][clerk_id] == false
    assert after_role["person"] == %{"id" => clerk_id, "named" => true}

    ehosctl!(context, ["withdraw", "ledger", "--env", @environment])
    withdrawn = ask!(context)

    assert Map.take(withdrawn, ~w(application check person)) ==
             Map.new(~w(application check person), &{&1, @not_agreed})
  end

  defp ehosctl!(context, args), do: json!(context.terminal, ["people" | args])

  # What the client answers the workload's questions about the run's people, the clerk first.
  defp ask!(context) do
    ids = for name <- ~w(clerk auditor stranger), do: context.people[name]["id"]

    output =
      client!(["run", "--no-start", "--no-deps-check", "ask.exs"], [
        {"EHOS_ISSUER", "https://#{Cluster.host()}"},
        {"EHOS_CLIENT_ID", context.own.client_id},
        {"EHOS_CLIENT_KEY_FILE", context.key_file},
        {"EHOS_CA_FILE", Path.expand(ca_file())},
        {"PEOPLE_QUERY", "own-#{context.run}-"},
        {"PEOPLE_IDS", Enum.join(ids, ",")},
        {"PEOPLE_CAPABILITY", @record}
      ])

    case Regex.run(~r/^PEOPLE_CLIENT (.+)$/m, output, capture: :all_but_first) do
      [json] -> json |> Jason.decode!() |> answered!(output)
      nil -> flunk("the client printed no answers:\n#{redacted(output)}")
    end
  end

  # Nothing here expects another error than `not_agreed`. The client says why only in its log, so
  # that is shown: statuses and reasons, never a credential.
  defp answered!(answers, output) do
    errors =
      for {_question, answer} <- answers,
          %{"error" => reason} <- List.wrap(answer),
          reason != "not_agreed",
          do: reason

    if errors != [],
      do: flunk("the client answered #{Enum.join(errors, ", ")}:\n#{redacted(output)}")

    answers
  end

  # Its dependencies as its mix.lock has them, before anything waits on EHOS.
  defp compiled! do
    client!(["deps.get", "--check-locked"], [])
    client!(["compile"], [])
  end

  # Mix in the client's own project: nothing of this run's Mix reaches it.
  defp client!(args, env) do
    env = [{"MIX_ENV", "prod"}, {"MIX_BUILD_PATH", nil}, {"MIX_DEPS_PATH", nil} | env]

    case System.cmd("mix", args, cd: @client, env: env, stderr_to_stdout: true) do
      {output, 0} -> output
      {output, status} -> flunk("mix #{hd(args)} exited #{status}:\n#{redacted(output)}")
    end
  end
end
