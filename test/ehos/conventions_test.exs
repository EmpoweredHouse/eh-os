defmodule Ehos.ConventionsTest do
  # D-160's rules that a test can hold (#1362), as ehos-tools' conventions test holds T-20: only a
  # behaviour's implementation reaches outside EHOS, the web layer asks a context rather than the
  # database, and no test changes a setting for every test running at the time. How the code is
  # read is `Ehos.Conventions`.
  use ExUnit.Case, async: true

  alias Ehos.Conventions

  # Paths no rule here covers, for good, each with its reason.
  @excluded %{
    "test/support/cluster/" =>
      "Scripts that run in a release, through `bin/ehos eval`, not in the test's VM: one may set " <>
        "the release's environment to configure what it runs.",
    "test/apps/" =>
      "Applications built on EHOS that the tests deploy, each with its own tests (and, once " <>
        "fetched, its own deps); `mix test` leaves them out too (`test_ignore_filters`)."
  }

  # Each call written before a rule, with the issue that moves it. An entry leaves the list when
  # its area moves, and the list is empty once those issues are closed.
  @before_the_rule %{
    {"lib/ehos/cluster.ex", :network, {K8s.Client, :run}} =>
      "Sends the governance plane's Kubernetes requests for the three cluster implementations (#1364).",
    {"lib/ehos/cluster.ex", :environment, {K8s.Conn, :from_service_account}} =>
      "Builds the in-cluster connection, which reads the Kubernetes service's address (#1364).",
    {"lib/ehos/operator/grants.ex", :environment, {System, :get_env}} =>
      "`run/0`, the operator's database grants job, reads the process environment itself (#1365).",
    {"lib/ehos/operator/reclaim.ex", :environment, {System, :get_env}} =>
      "`run/0`, the operator's reclaim job, reads the process environment itself (#1365).",
    {"lib/ehos/telemetry/follower.ex", :network, {Req, :parse_message}} =>
      "Reads the log store's streamed response, which `Ehos.Telemetry.StoreImpl` started (#1366).",
    {"lib/ehos/telemetry/follower.ex", :network, {Req, :cancel_async_response}} =>
      "Cancels the log store's streamed response when the follower stops (#1366).",
    {"lib/mix/tasks/ehos.release.file.ex", :program, {System, :cmd}} =>
      "Runs `git` to find the previous release and whether its migrations changed (#1367).",
    {"tools/ehos_dev/test/mix/tasks/ehos.server.check_test.exs", :test_setting,
     {System, :put_env}} =>
      "Sets and restores the OCI variables `mix ehos.server.check` reads (#1368).",
    {"tools/ehos_dev/test/mix/tasks/ehos.server.check_test.exs", :test_setting,
     {System, :delete_env}} => "Clears the OCI variables `mix ehos.server.check` reads (#1368).",
    {"tools/ehos_dev/test/mix/tasks/ehos.ehosctl.fetch_test.exs", :test_setting,
     {System, :put_env}} =>
      "Restores `EHOSCTL_RELEASE_TOKEN` after `mix ehos.ehosctl.fetch` (#1368).",
    {"tools/ehos_dev/test/mix/tasks/ehos.ehosctl.fetch_test.exs", :test_setting,
     {System, :delete_env}} =>
      "Clears `EHOSCTL_RELEASE_TOKEN` around `mix ehos.ehosctl.fetch` (#1368)."
  }

  # What the user allowed for good, apart from the calls written before a rule.
  @allowed %{
    {"test/support/ehosctl.ex", :test_setting, {System, :delete_env}} =>
      "`take_release_token/0` deletes `EHOSCTL_RELEASE_TOKEN` once, before any test runs, so no " <>
        "process a test starts inherits the token; allowed by the user on 7 November 2026 (#1260)."
  }

  @lib_rules [:program, :network, :dns, :environment, :mail]

  setup_all do
    lib =
      for {module, path} <- Conventions.lib_modules(),
          do: {module, path, Conventions.lib_calls(module, Conventions.object_code(module))}

    %{lib: lib}
  end

  test "only a behaviour's implementation runs a program, reaches the network, resolves DNS, " <>
         "reads the process environment or sends mail",
       %{lib: lib} do
    # None when the beams were compiled at another path: then this test would check nothing.
    assert lib != []

    in_functions =
      for {module, path, calls} <- lib,
          not Conventions.implementation?(module),
          {rule, call} <- calls,
          rule in @lib_rules,
          do: {path, rule, call}

    paths = lib |> Enum.map(&elem(&1, 1)) |> Enum.uniq()

    while_compiling =
      paths
      |> Task.async_stream(&{&1, Conventions.compile_time_calls(&1)}, timeout: :infinity)
      |> Enum.flat_map(fn {:ok, {path, calls}} ->
        for {rule, call} <- calls, rule in @lib_rules, do: {path, rule, call}
      end)

    assert_listed(in_functions ++ while_compiling, @lib_rules)
  end

  test "no module of the web layer calls Ehos.Repo or runs SQL", %{lib: lib} do
    assert Enum.any?(lib, fn {_module, path, _calls} -> web?(path) end)

    found =
      for {_module, path, calls} <- lib,
          web?(path),
          {:repo, call} <- calls,
          do: {path, :repo, call}

    assert_listed(found, [:repo])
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
      files
      |> Enum.filter(&Conventions.may_change_a_setting?/1)
      |> Enum.flat_map(fn path ->
        for {rule, call} <- Conventions.test_setting_calls(path), do: {path, rule, call}
      end)

    assert_listed(found, [:test_setting])
  end

  test "every entry of the lists names a rule this test holds" do
    named = for {_path, rule, _call} <- Map.keys(listed()), do: rule
    assert Enum.uniq(named) -- Conventions.rules() == []
  end

  test "sees a way out called through an alias, an import, a capture or apply" do
    {:module, module, beam, _} =
      defmodule Hidden do
        @moduledoc false
        @compile :debug_info
        alias Ehos.Repo, as: Store
        alias System, as: S
        import System, only: [get_env: 1]

        def run, do: Enum.map(["true"], &S.cmd(&1, []))
        def shell, do: Mix.shell().cmd("true")
        def home, do: get_env("HOME")
        def fetch(url), do: apply(Req, :get!, [url])
        def resolve(name), do: :inet_res.lookup(name, :in, :a)
        def mail(email), do: Ehos.Mailer.deliver(email)
        def rows(query), do: Store.all(query)
      end

    calls = Conventions.lib_calls(module, beam)
    :code.purge(module)
    :code.delete(module)

    assert calls == [
             {:dns, {:inet_res, :lookup}},
             {:environment, {System, :get_env}},
             {:mail, {Ehos.Mailer, :deliver}},
             {:network, {Req, :get!}},
             {:program, {Mix.Shell, :cmd}},
             {:program, {System, :cmd}},
             {:repo, {Ehos.Repo, :all}}
           ]
  end

  @tag :tmp_dir
  test "sees a way out that runs while a module compiles, through an alias, and none in a " <>
         "function, a type or a quote",
       %{tmp_dir: tmp_dir} do
    path = Path.join(tmp_dir, "compiled.ex")

    File.write!(path, """
    defmodule Compiled do
      alias :os, as: OS
      @type response :: Req.Response.t()
      @user OS.getenv(~c"USER")
      @ast quote(do: System.cmd("true", []))
      @said "System.cmd(\\"git\\", [])"

      if System.get_env("CI"), do: def(ci?, do: true)

      def home, do: System.fetch_env!("HOME")
    end
    """)

    assert Conventions.compile_time_calls(path) == [
             {:environment, {System, :get_env}},
             {:environment, {:os, :getenv}}
           ]
  end

  @tag :tmp_dir
  test "sees a test change the environment through a capture, an alias, an import or apply",
       %{tmp_dir: tmp_dir} do
    path = Path.join(tmp_dir, "setting_test.exs")

    File.write!(path, """
    alias Application, as: A
    import System, only: [put_env: 2]
    Enum.each(["HOME"], &System.delete_env/1)
    A.put_env(:ehos, :role, :operator)
    put_env("HOME", "/tmp")
    apply(:os, :putenv, [~c"HOME", ~c"/tmp"])
    Application.get_env(:ehos, :role)
    """)

    assert Conventions.may_change_a_setting?(path)

    assert Conventions.test_setting_calls(path) == [
             {:test_setting, {Application, :put_env}},
             {:test_setting, {System, :delete_env}},
             {:test_setting, {System, :put_env}},
             {:test_setting, {:os, :putenv}}
           ]
  end

  test "a finding the lists do not name, and an entry that finds nothing any more, both fail" do
    listed = %{
      {"lib/a.ex", :environment, {System, :get_env}} => "reason",
      {"lib/b.ex", :environment, {System, :get_env}} => "reason",
      {"lib/c.ex", :program, {System, :cmd}} => "reason"
    }

    found = [
      {"lib/a.ex", :environment, {System, :get_env}},
      {"lib/a.ex", :environment, {System, :fetch_env!}}
    ]

    assert Conventions.unlisted_and_stale(found, listed, [:environment]) ==
             {["lib/a.ex breaks environment: {System, :fetch_env!}"],
              ["lib/b.ex (environment): {System, :get_env}"]}
  end

  test "takes an XImpl that declares its behaviour X as an implementation, and nothing else" do
    assert Conventions.implementation?(Ehos.DNSImpl)
    refute Conventions.implementation?(Ehos.DNS)
    refute Conventions.implementation?(Ehos.Mailer)
  end

  defp assert_listed(found, rules) do
    {unlisted, stale} = Conventions.unlisted_and_stale(found, listed(), rules)

    assert unlisted == [],
           "These reach outside EHOS past a behaviour, call the database from the web layer, " <>
             ~s|or change a setting for every test (D-160, CONTRIBUTING.md, "Code" and "Tests"):\n| <>
             Enum.join(unlisted, "\n")

    assert stale == [],
           "These are listed and no longer break their rule; take them off the list:\n" <>
             Enum.join(stale, "\n")
  end

  defp listed, do: Map.merge(@before_the_rule, @allowed)

  defp web?(path), do: path == "lib/ehos_web.ex" or String.starts_with?(path, "lib/ehos_web/")

  defp excluded?(path), do: Enum.any?(Map.keys(@excluded), &String.starts_with?(path, &1))
end
