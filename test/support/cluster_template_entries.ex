defmodule Ehos.ClusterTemplateEntries do
  @moduledoc """
  What the cluster tests of a template's entries (D-161) share: the template `role-entries` with a
  role entry for a colleague and the standing people agreement for ledger, a developer signed in
  to the released `ehosctl` in a terminal of their own, and ledger's build registered from a bundle
  whose manifest asks to read the people. test/cluster/template_entries_test.exs and
  template_entries_full_test.exs each make their own, through
  test/support/cluster/template_entries.exs, where each preview's entries are read too.

  Nothing here prints a credential or a password: a failure message reaches CI's log.
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  import Ehos.ClusterCase, only: [governance_eval!: 3, require_pull_credential!: 1]
  import Ehos.Ehosctl, only: [binary!: 0, json!: 2, login!: 3, terminal!: 3]
  import ExUnit.Assertions, only: [assert: 1, flunk: 1]
  import ExUnit.Callbacks, only: [on_exit: 1]

  alias Ehos.Dev.Cluster

  @script "test/support/cluster/template_entries.exs"
  @marker "TEMPLATE_ENTRIES"
  @image Ehos.FirstDeployment.image()

  @doc """
  Makes the template, its entries and the people, signs the developer in and registers the build.
  Returns the context: the developer's `terminal`, the `template`'s name, the `build`'s id, the
  `colleague`'s id, and a `suffix` unique to the run for the previews' names. The terminal's
  directory is removed when the module's tests end. Call it from `setup_all`.
  """
  @spec set_up!() :: map()
  def set_up! do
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

  @doc """
  Deploys the build to ledger's preview `name` with `ehosctl deploy` and `flags`, and returns what
  it printed. `ehosctl deploy` waits until the deployment is active, and exits 0 only then; a
  template's entries are given when the version is in force, before it answers (D-161, rules 3
  and 6).
  """
  @spec deployed!(map(), String.t(), [String.t()]) :: map()
  def deployed!(%{terminal: terminal, build: build}, name, flags) do
    deployed = json!(terminal, ["deploy", "ledger", "--env", name, "--build", build] ++ flags)
    assert deployed["outcome"] == "active"
    deployed
  end

  @doc "What the preview `name` holds from its template, as EHOS reads it."
  @spec given(String.t()) :: map()
  def given(name), do: governance_eval!(@script, @marker, action: "given", environment: name)

  @doc "Removes the preview `name`, as the console removes one, when it is there."
  @spec removed(String.t()) :: term()
  def removed(name), do: governance_eval!(@script, @marker, action: "remove", environment: name)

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
