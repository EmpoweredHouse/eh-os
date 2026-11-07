defmodule Ehos.ConventionsTest do
  # D-160's rules that a test can hold (#1362), as ehos-tools' conventions test holds T-20: only a
  # behaviour's implementation reaches outside EHOS, the web layer asks a context rather than
  # `Ehos.Repo`, and no test changes a setting for every test running at the time. How the code is
  # read is `Ehos.Conventions`.
  use ExUnit.Case, async: true

  alias Ehos.Conventions

  # Paths no rule here covers, for good, each with its reason.
  @excluded %{
    "test/support/cluster/" =>
      "Scripts that run in a release, through `bin/ehos eval`, not in the test's VM: setting the " <>
        "release's environment there is how a cluster test configures what it runs."
  }

  # Each file written before a rule, with the rule it breaks and the issue that moves it. A file
  # leaves the list when its area moves; the list is empty at the end of the plan's step 11.
  @before_the_rule %{
    {"lib/ehos/cluster.ex", :http} =>
      "Sends the governance plane's Kubernetes requests for the three cluster implementations (#1364).",
    {"lib/ehos/operator/grants.ex", :environment} =>
      "`run/0`, the operator's database grants job, reads the process environment itself (#1365).",
    {"lib/ehos/operator/reclaim.ex", :environment} =>
      "`run/0`, the operator's reclaim job, reads the process environment itself (#1365).",
    {"lib/ehos/telemetry/follower.ex", :http} =>
      "Reads and cancels the log store's streamed response, which `Ehos.Telemetry.StoreImpl` " <>
        "started (#1366).",
    {"lib/mix/tasks/ehos.release.file.ex", :program} =>
      "Runs `git` to find the previous release and whether its migrations changed (#1367).",
    {"tools/ehos_dev/test/mix/tasks/ehos.server.check_test.exs", :test_setting} =>
      "Sets and restores the OCI variables `mix ehos.server.check` reads (#1368).",
    {"tools/ehos_dev/test/mix/tasks/ehos.ehosctl.fetch_test.exs", :test_setting} =>
      "Clears and restores `EHOSCTL_RELEASE_TOKEN` around `mix ehos.ehosctl.fetch` (#1368)."
  }

  # What the user allowed for good, apart from the files written before a rule.
  @allowed %{
    {"test/support/ehosctl.ex", :test_setting} =>
      "`take_release_token/0` deletes `EHOSCTL_RELEASE_TOKEN` once, before any test runs, so no " <>
        "process a test starts inherits the token; allowed by the user on 7 November 2026 (#1260)."
  }

  setup_all do
    %{lib: Conventions.lib_modules()}
  end

  test "only a behaviour's implementation runs a program, calls HTTP, resolves DNS, reads the " <>
         "process environment or sends mail",
       %{lib: lib} do
    # None when the beams were compiled at another path: then this test would check nothing.
    assert lib != []

    found =
      for {module, path} <- lib,
          not Conventions.implementation?(module),
          {rule, call} <- Conventions.lib_calls(module, Conventions.object_code(module)),
          rule != :repo_in_web,
          do: {path, rule, call}

    assert_listed(found ++ attribute_findings(), [:program, :http, :dns, :environment, :mail])
  end

  test "no module of the web layer calls Ehos.Repo", %{lib: lib} do
    assert Enum.any?(lib, fn {_module, path} -> web?(path) end)

    found =
      for {module, path} <- lib,
          web?(path),
          {:repo_in_web, call} <- Conventions.lib_calls(module, Conventions.object_code(module)),
          do: {path, :repo_in_web, call}

    assert_listed(found, [:repo_in_web])
  end

  test "no test changes the application's or the process's environment" do
    files =
      for pattern <- ["test/**/*.{ex,exs}", "tools/ehos_dev/test/**/*.{ex,exs}"],
          file <- Path.wildcard(Path.join(Conventions.root(), pattern)),
          path = Path.relative_to(file, Conventions.root()),
          not excluded?(path),
          do: path

    assert files != []

    found =
      for path <- files,
          {rule, call} <- Conventions.test_setting_calls(path),
          do: {path, rule, call}

    assert_listed(found, [:test_setting])
  end

  test "sees a way out called through an alias, an import or a capture" do
    {:module, module, beam, _} =
      defmodule Hidden do
        @moduledoc false
        @compile :debug_info
        alias Ehos.Repo, as: Store
        alias System, as: S
        import System, only: [get_env: 1]

        def run, do: Enum.map(["true"], &S.cmd(&1, []))
        def home, do: get_env("HOME")
        def fetch(url), do: Req.get!(url)
        def resolve(name), do: :inet_res.lookup(name, :in, :a)
        def mail(email), do: Ehos.Mailer.deliver(email)
        def rows(query), do: Store.all(query)
      end

    assert Conventions.lib_calls(module, beam) == [
             {:dns, {:inet_res, :lookup}},
             {:environment, {System, :get_env}},
             {:http, {Req, :get!}},
             {:mail, {Ehos.Mailer, :deliver}},
             {:program, {System, :cmd}},
             {:repo_in_web, {Ehos.Repo, :all}}
           ]
  end

  @tag :tmp_dir
  test "sees a way out called in a module attribute, and none in a type or a quote",
       %{tmp_dir: tmp_dir} do
    path = Path.join(tmp_dir, "attributes.ex")

    File.write!(path, """
    defmodule Attributes do
      @type response :: Req.Response.t()
      @home System.get_env("HOME")
      @ast quote(do: System.cmd("true", []))
      @said "System.cmd(\\"git\\", [])"
    end
    """)

    assert Conventions.attribute_calls(path) == [{:environment, {System, :get_env}}]
  end

  @tag :tmp_dir
  test "sees a test change the environment, a capture too", %{tmp_dir: tmp_dir} do
    path = Path.join(tmp_dir, "setting_test.exs")

    File.write!(path, """
    Application.put_env(:ehos, :role, :operator)
    Enum.each(["HOME"], &System.delete_env/1)
    Application.get_env(:ehos, :role)
    """)

    assert Conventions.test_setting_calls(path) == [
             {:test_setting, {Application, :put_env}},
             {:test_setting, {System, :delete_env}}
           ]
  end

  test "takes an XImpl that declares its behaviour X as an implementation, and nothing else" do
    assert Conventions.implementation?(Ehos.DNSImpl)
    refute Conventions.implementation?(Ehos.DNS)
    refute Conventions.implementation?(Ehos.Mailer)
  end

  # A finding the lists name passes; one they do not fails, and so does an entry of `rules` that
  # finds nothing any more, so the lists only shrink.
  defp assert_listed(found, rules) do
    listed = Map.merge(@before_the_rule, @allowed)

    unlisted =
      for {path, rule, call} <- found,
          not Map.has_key?(listed, {path, rule}),
          do: "#{path} breaks #{rule}: #{inspect(call)}"

    assert unlisted == [],
           "These reach outside EHOS past a behaviour, call Ehos.Repo from the web layer, or " <>
             ~s|change a setting for every test (D-160, CONTRIBUTING.md, "Code" and "Tests"):\n| <>
             Enum.join(Enum.uniq(unlisted), "\n")

    broken = MapSet.new(found, fn {path, rule, _call} -> {path, rule} end)

    stale =
      for {path, rule} = entry <- Map.keys(listed),
          rule in rules,
          entry not in broken,
          do: "#{path} (#{rule})"

    assert stale == [],
           "These are listed and no longer break their rule; take them off the list:\n" <>
             Enum.join(Enum.sort(stale), "\n")
  end

  defp attribute_findings do
    for file <- Path.wildcard(Path.join(Conventions.root(), "lib/**/*.ex")),
        path = Path.relative_to(file, Conventions.root()),
        {rule, call} <- Conventions.attribute_calls(path),
        rule != :repo_in_web,
        do: {path, rule, call}
  end

  defp web?(path), do: String.starts_with?(path, "lib/ehos_web/")

  defp excluded?(path), do: Enum.any?(Map.keys(@excluded), &String.starts_with?(path, &1))
end
