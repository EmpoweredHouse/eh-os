defmodule Ehos.Dev.ChartTest do
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.Dev.Chart
  alias Ehos.Dev.CommandRunnerMock

  setup :verify_on_exit!

  @moduletag :tmp_dir

  @plugins "NAME    \tVERSION\tTYPE  \nunittest\t1.1.2  \tcli/v1\n"
  @readme "# The EHOS chart\n"
  @unittest_install [
    "plugin",
    "install",
    "https://github.com/helm-unittest/helm-unittest",
    "--version",
    "v1.1.2",
    "--verify=false"
  ]

  # A chart directory holding only what the checks read: its README.
  setup %{tmp_dir: tmp_dir} do
    chart = Path.join(tmp_dir, "ehos")
    File.mkdir_p!(chart)
    File.write!(Path.join(chart, "README.md"), @readme)
    %{chart: chart}
  end

  describe "check/1 on a correct chart" do
    test "passes lint, the chart's tests, validation and the docs check, in that order", %{
      chart: chart
    } do
      mock_tools()

      checks = check(chart)

      assert Enum.map(checks, &elem(&1, 1)) == ~w(lint unittest kubeconform docs)
      assert failures(checks) == []
    end

    test "lints strictly, in ehos-system, with every required value set", %{chart: chart} do
      mock_tools(%{["lint" | :_] => &send_args/1})

      check(chart)

      assert_received {:args, ["lint", ^chart, "--strict", "--namespace", "ehos-system" | set]}
      assert "image.digest=sha256:" <> digest = Enum.at(set, 1)
      assert String.length(digest) == 64
      assert "governance.host=ehos.example.com" in set
    end

    test "validates against Kubernetes 1.37.1 and the pinned CRDs catalog, skipping only CRD objects",
         %{chart: chart} do
      test_pid = self()

      mock_tools(%{
        kubeconform: fn args ->
          send(test_pid, {:kubeconform, args})
          {"Summary: 11 valid\n", 0}
        end
      })

      check(chart)

      assert_received {:kubeconform, args}
      assert ["-strict", "-summary", "-kubernetes-version", "1.37.1" | rest] = args
      assert ["-schema-location", "default", "-schema-location", catalog | rest] = rest
      assert catalog =~ ~r"^https://raw.githubusercontent.com/datreeio/CRDs-catalog/[0-9a-f]{40}/"
      assert ["-skip", "CustomResourceDefinition", "-cache", cache, _rendered_dir] = rest
      assert File.dir?(cache)
    end
  end

  describe "check/1 reports" do
    test "a failing lint with helm's own output", %{chart: chart} do
      mock_tools(%{["lint" | :_] => fn _args -> {"[ERROR] templates/: bad\n", 1} end})

      assert failures(check(chart)) == [{"lint", "`helm` failed:\n[ERROR] templates/: bad\n"}]
    end

    test "a missing helm-unittest plugin, and how to install it", %{chart: chart} do
      mock_tools(%{["plugin", "list"] => fn _args -> {"NAME\tVERSION\n", 0} end})

      assert failures(check(chart)) == [
               {"unittest", "helm-unittest 1.1.2 is not installed. Run `mix ehos.chart.setup`"}
             ]
    end

    test "another version of helm-unittest as not installed", %{chart: chart} do
      mock_tools(%{["plugin", "list"] => fn _args -> {"unittest\t1.0.3\tcli/v1\n", 0} end})

      assert failures(check(chart)) == [
               {"unittest", "helm-unittest 1.1.2 is not installed. Run `mix ehos.chart.setup`"}
             ]
    end

    test "an object kubeconform rejects", %{chart: chart} do
      mock_tools(%{kubeconform: fn _args -> {"Deployment is invalid: bogusField\n", 1} end})

      assert failures(check(chart)) == [
               {"kubeconform", "`kubeconform` failed:\nDeployment is invalid: bogusField\n"}
             ]
    end

    test "a chart that does not render, without running kubeconform", %{chart: chart} do
      mock_tools(%{
        ["template" | :_] => fn _args -> {"Error: image.digest is required\n", 1} end,
        kubeconform: fn _args -> flunk("kubeconform ran on a chart that did not render") end
      })

      assert failures(check(chart)) == [
               {"kubeconform", "`helm` failed:\nError: image.digest is required\n"}
             ]
    end

    test "a missing kubeconform, and how to install it", %{chart: chart} do
      mock_tools(%{kubeconform: fn _args -> {:error, :not_found} end})

      assert failures(check(chart)) == [
               {"kubeconform",
                "`kubeconform` is not installed. Run `asdf install` in this directory"}
             ]
    end

    test "a README that differs from what helm-docs generates", %{chart: chart} do
      mock_tools(%{docs: "# The EHOS chart\n\n| a new value |\n"})

      assert failures(check(chart)) == [
               {"docs",
                "#{chart}/README.md is out of date. " <>
                  "Run `helm-docs --chart-search-root #{chart}` and commit it"}
             ]
    end

    test "that the committed README is left alone", %{chart: chart} do
      mock_tools(%{docs: "# Something else\n"})

      check(chart)

      assert File.read!(Path.join(chart, "README.md")) == @readme
    end
  end

  describe "setup/1" do
    test "does nothing when the pinned plugin is installed" do
      mock_plugin_list(@plugins)

      assert Chart.setup(runner: CommandRunnerMock) == {:ok, "helm-unittest 1.1.2 is installed"}
    end

    test "installs the pinned version, unverified because it is not signed" do
      mock_plugin_list("NAME\tVERSION\n")
      mock_plugin_install({"Installed plugin: unittest\n", 0})

      assert Chart.setup(runner: CommandRunnerMock) == {:ok, "installed helm-unittest 1.1.2"}
    end

    test "replaces another version" do
      mock_plugin_list("unittest\t1.0.3\n")
      mock_plugin_uninstall({"", 0})
      mock_plugin_install({"", 0})

      assert Chart.setup(runner: CommandRunnerMock) == {:ok, "installed helm-unittest 1.1.2"}
    end

    test "reports a failed uninstall of another version instead of installing over it" do
      mock_plugin_list("unittest\t1.0.3\n")
      mock_plugin_uninstall({"permission denied\n", 1})

      assert Chart.setup(runner: CommandRunnerMock) ==
               {:error, "uninstalling helm-unittest 1.0.3 failed:\npermission denied\n"}
    end

    test "reports a failed installation with helm's output" do
      mock_plugin_list("")
      mock_plugin_install({"no route to host\n", 1})

      assert Chart.setup(runner: CommandRunnerMock) ==
               {:error, "installing helm-unittest failed:\nno route to host\n"}
    end

    test "says how to install helm when it is missing" do
      mock_helm_missing()

      assert Chart.setup(runner: CommandRunnerMock) ==
               {:error, "`helm` is not installed. Run `asdf install` in this directory"}
    end
  end

  # Stubs every tool the checks run with a passing result. `overrides` replaces one: a helm
  # subcommand by its leading arguments (`["lint" | :_]` matches any `helm lint …`), `:kubeconform`,
  # or `:docs` with the README helm-docs writes (by default the committed one).
  defp mock_tools(overrides \\ %{}) do
    stub(CommandRunnerMock, :run, fn
      "helm", args ->
        overrides
        |> Enum.find_value(&helm_override(&1, args))
        |> Kernel.||(&helm/1)
        |> then(& &1.(args))

      "kubeconform", args ->
        Map.get(overrides, :kubeconform, fn _args -> {"Summary: valid\n", 0} end).(args)

      "helm-docs", ["--chart-search-root", copy] ->
        File.write!(Path.join(copy, "README.md"), Map.get(overrides, :docs, @readme))
        {"", 0}
    end)
  end

  defp helm_override({key, fun}, args) when is_list(key), do: if(prefix?(key, args), do: fun)
  defp helm_override(_override, _args), do: nil

  defp helm(["plugin", "list"]), do: {@plugins, 0}
  defp helm(_args), do: {"", 0}

  defp prefix?(:_, _args), do: true
  defp prefix?([], []), do: true
  defp prefix?([same | key], [same | args]), do: prefix?(key, args)
  defp prefix?(_key, _args), do: false

  defp send_args(args) do
    send(self(), {:args, args})
    {"", 0}
  end

  # Checks `chart` with the mocked tools, keeping kubeconform's cache beside it.
  defp check(chart) do
    Chart.check(
      runner: CommandRunnerMock,
      chart: chart,
      schema_cache: Path.join(Path.dirname(chart), "schemas")
    )
  end

  defp failures(checks), do: for({:error, name, message} <- checks, do: {name, message})

  defp mock_plugin_list(output),
    do: expect(CommandRunnerMock, :run, fn "helm", ["plugin", "list"] -> {output, 0} end)

  # The pinned version, unverified because it is not signed.
  defp mock_plugin_install(answer),
    do: expect(CommandRunnerMock, :run, fn "helm", @unittest_install -> answer end)

  defp mock_plugin_uninstall(answer),
    do:
      expect(CommandRunnerMock, :run, fn "helm", ["plugin", "uninstall", "unittest"] ->
        answer
      end)

  defp mock_helm_missing,
    do: expect(CommandRunnerMock, :run, fn "helm", _args -> {:error, :not_found} end)
end
