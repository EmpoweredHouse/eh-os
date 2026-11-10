defmodule Ehos.Cluster.TemplateEntriesTest do
  # D-161's last two Confirmation tests (#1474): the `ehosctl` a developer installs, the released
  # binary, makes ledger's previews against EHOS on the local cluster, from an environment template
  # that holds, for ledger, a role entry for a colleague and the standing people agreement:
  #
  # 1. `deploy --create-env --no-role-bindings`, then `deploy` again, gives the preview neither the
  #    colleague's role binding nor the people agreement;
  # 2. the same developer and build without the flag give it both, each from the template;
  # 3. `env create --no-role-bindings`, then `deploy` twice, gives it neither.
  #
  # The build is ehos-ledger's image, by digest, with its manifest raised to `ehos.manifest/v3`
  # asking to read the people, which is what a template's people agreement is given for (D-161,
  # rule 6): `deploy --create-env` takes only a build, so the developer registers one with
  # `ehosctl builds register` from a bundle the test writes. What each preview holds is read in EHOS
  # (test/support/cluster/template_entries.exs), not from `ehosctl`'s words.
  #
  # The previews are made one at a time, each removed before the next, since ledger may hold three
  # ephemeral environments and the other modules keep one (environment.exs). The template, its
  # entries and the people are made through the functions the console calls; new people every run.
  #
  # What it needs is what Stage 7's closing test needs (test/cluster/ehosctl_test.exs, Ehos.Ehosctl),
  # without ehos-ledger's checkout. Not async: deploying takes a while. Nothing it prints holds a
  # credential or a password: a failure message reaches CI's log.
  use Ehos.ClusterCase, async: false

  import Ehos.Ehosctl

  alias Ehos.Dev.Cluster

  @moduletag timeout: :timer.minutes(30)
  @moduletag evidence: "D-161"

  @script "test/support/cluster/template_entries.exs"
  @marker "TEMPLATE_ENTRIES"
  @image Ehos.FirstDeployment.image()

  setup_all do
    require_pull_credential!(@image)

    case :inet.getaddr(String.to_charlist(Cluster.host()), :inet) do
      {:ok, {127, 0, 0, 1}} -> :ok
      other -> flunk("#{Cluster.host()} resolves to #{inspect(other)}, not 127.0.0.1")
    end

    run = System.system_time(:millisecond)

    # Matched without printing it: what does not match would show the password in CI's log.
    {template, developer, colleague} =
      case governance_eval!(@script, @marker,
             action: "entries",
             run: run,
             manifest: File.read!(Ehos.FirstDeployment.manifest())
           ) do
        %{"template" => t, "developer" => d, "colleague" => c} -> {t, d, c}
        other -> flunk("#{@script} printed #{inspect(Map.keys(other))}")
      end

    # In the repository rather than a shared temporary directory, the user's alone, as ehosctl
    # asks of where it keeps a sign-in; removed with the sign-in in it.
    root =
      Path.expand("_build/cluster-tests/template-entries-#{System.unique_integer([:positive])}")

    File.mkdir_p!(root)
    File.chmod!(root, 0o700)
    on_exit(fn -> File.rm_rf!(root) end)

    # A person's terminal, not a job's: on CI's runner, `builds register` would otherwise state
    # what the job's event says of the pull request.
    terminal =
      root
      |> terminal!("developer", binary!())
      |> Map.update!(:env, &(&1 ++ [{"GITHUB_ACTIONS", nil}, {"GITHUB_EVENT_PATH", nil}]))

    _signed_in = login!(terminal, "https://#{Cluster.host()}", developer)

    %{"build" => %{"id" => build}} =
      json!(terminal, ["builds", "register", bundle!(root), "--image", @image])

    %{
      terminal: terminal,
      template: template,
      build: build,
      colleague: colleague["id"],
      suffix: rem(run, 1_000_000)
    }
  end

  test "deploy --create-env --no-role-bindings makes a preview that gets nothing from its template, however often the developer deploys",
       context do
    name = "ledger-without-#{context.suffix}"
    on_exit(fn -> removed(name) end)

    first =
      deployed!(context, name, [
        "--create-env",
        "--template",
        context.template,
        "--no-role-bindings"
      ])

    assert %{"name" => ^name} = first["created_environment"]
    _again = deployed!(context, name, [])

    assert given(name) == %{
             "template_entries" => false,
             "role_bindings" => [],
             "people_agreements" => []
           }
  end

  test "deploy --create-env without the flag gives the same developer and build's preview the colleague's role and the people agreement, from the template",
       context do
    name = "ledger-with-#{context.suffix}"
    on_exit(fn -> removed(name) end)

    first = deployed!(context, name, ["--create-env", "--template", context.template])
    assert %{"name" => ^name} = first["created_environment"]

    assert given(name) == %{
             "template_entries" => true,
             "role_bindings" => [
               %{
                 "person_id" => context.colleague,
                 "role" => "ledger.auditor",
                 "from_template" => true
               }
             ],
             "people_agreements" => [%{"from_template" => true, "withdrawn" => false}]
           }
  end

  test "env create --no-role-bindings makes a preview that gets nothing from its template, deployed to twice",
       %{terminal: terminal} = context do
    name = "ledger-made-#{context.suffix}"
    on_exit(fn -> removed(name) end)

    _created =
      json!(terminal, [
        "env",
        "create",
        name,
        "--app",
        "ledger",
        "--template",
        context.template,
        "--no-role-bindings"
      ])

    for _twice <- 1..2, do: deployed!(context, name, [])

    assert given(name) == %{
             "template_entries" => false,
             "role_bindings" => [],
             "people_agreements" => []
           }
  end

  # `ehosctl deploy` waits until the deployment is active, and exits 0 only then; a template's
  # entries are given when the version is in force, before it answers (D-161, rules 3 and 6).
  defp deployed!(%{terminal: terminal, build: build}, name, flags) do
    deployed = json!(terminal, ["deploy", "ledger", "--env", name, "--build", build] ++ flags)
    assert deployed["outcome"] == "active"
    deployed
  end

  defp given(name), do: governance_eval!(@script, @marker, action: "given", environment: name)

  defp removed(name), do: governance_eval!(@script, @marker, action: "remove", environment: name)

  # A bundle as `mix eh_os_contract.bundle` writes one (docs/bundle.md): ehos-ledger's manifest as a
  # v3 that asks to read the people, as test/cluster/people_directory_test.exs raises it, and no
  # graph document.
  defp bundle!(root) do
    dir = Path.join(root, "bundle")
    File.mkdir_p!(dir)

    manifest =
      Ehos.FirstDeployment.manifest()
      |> File.read!()
      |> Jason.decode!()
      |> Map.merge(%{"schema" => "ehos.manifest/v3", "ehos_yaml" => "ehos.yaml/v3"})
      |> put_in(["needs", "people"], "read")
      |> Jason.encode!()

    File.write!(Path.join(dir, "ehos.manifest.json"), manifest)

    index = %{
      "schema" => "ehos.bundle/v1",
      "manifest" => %{
        "path" => "ehos.manifest.json",
        "bytes" => byte_size(manifest),
        "sha256" => :sha256 |> :crypto.hash(manifest) |> Base.encode16(case: :lower)
      },
      "graph" => []
    }

    File.write!(Path.join(dir, "bundle.json"), Jason.encode!(index))
    dir
  end
end
