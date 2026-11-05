defmodule Ehos.Dev.ChartTest do
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.Dev.Chart
  alias Ehos.Dev.CommandRunnerMock

  setup :verify_on_exit!

  @moduletag :tmp_dir

  @plugins "NAME    \tVERSION\tTYPE  \nunittest\t1.1.2  \tcli/v1\n"
  @readme "# The EHOS chart\n"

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
      stub_tools()

      checks = check(chart)

      assert Enum.map(checks, &elem(&1, 1)) == ~w(lint unittest kubeconform docs)
      assert failures(checks) == []
    end

    test "lints strictly, in ehos-system, with every required value set", %{chart: chart} do
      stub_tools(%{["lint" | :_] => &send_args/1})

      check(chart)

      assert_received {:args, ["lint", ^chart, "--strict", "--namespace", "ehos-system" | set]}
      assert "image.digest=sha256:" <> digest = Enum.at(set, 1)
      assert String.length(digest) == 64
      assert "governance.host=ehos.example.com" in set
    end

    test "validates against Kubernetes 1.37.1 and the pinned CRDs catalog, skipping only CRD objects",
         %{chart: chart} do
      test_pid = self()

      stub_tools(%{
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
      stub_tools(%{["lint" | :_] => fn _args -> {"[ERROR] templates/: bad\n", 1} end})

      assert [{"lint", message}] = failures(check(chart))
      assert message =~ "`helm` failed"
      assert message =~ "[ERROR] templates/: bad"
    end

    test "a missing helm-unittest plugin, and how to install it", %{chart: chart} do
      stub_tools(%{["plugin", "list"] => fn _args -> {"NAME\tVERSION\n", 0} end})

      assert [{"unittest", message}] =
               failures(check(chart))

      assert message =~ "helm-unittest 1.1.2 is not installed. Run `mix ehos.chart.setup`"
    end

    test "another version of helm-unittest as not installed", %{chart: chart} do
      stub_tools(%{["plugin", "list"] => fn _args -> {"unittest\t1.0.3\tcli/v1\n", 0} end})

      assert [{"unittest", message}] =
               failures(check(chart))

      assert message =~ "helm-unittest 1.1.2 is not installed"
    end

    test "an object kubeconform rejects", %{chart: chart} do
      stub_tools(%{kubeconform: fn _args -> {"Deployment is invalid: bogusField\n", 1} end})

      assert [{"kubeconform", message}] =
               failures(check(chart))

      assert message =~ "bogusField"
    end

    test "a chart that does not render, without running kubeconform", %{chart: chart} do
      stub_tools(%{
        ["template" | :_] => fn _args -> {"Error: image.digest is required\n", 1} end,
        kubeconform: fn _args -> flunk("kubeconform ran on a chart that did not render") end
      })

      assert [{"kubeconform", message}] =
               failures(check(chart))

      assert message =~ "`helm` failed"
      assert message =~ "image.digest is required"
    end

    test "a missing kubeconform, and how to install it", %{chart: chart} do
      stub_tools(%{kubeconform: fn _args -> {:error, :not_found} end})

      assert [{"kubeconform", message}] =
               failures(check(chart))

      assert message == "`kubeconform` is not installed. Run `asdf install` in this directory"
    end

    test "a README that differs from what helm-docs generates", %{chart: chart} do
      stub_tools(%{docs: "# The EHOS chart\n\n| a new value |\n"})

      assert [{"docs", message}] = failures(check(chart))
      assert message =~ "README.md is out of date"
    end

    test "that the committed README is left alone", %{chart: chart} do
      stub_tools(%{docs: "# Something else\n"})

      check(chart)

      assert File.read!(Path.join(chart, "README.md")) == @readme
    end
  end

  describe "setup/1" do
    test "does nothing when the pinned plugin is installed" do
      expect(CommandRunnerMock, :run, fn "helm", ["plugin", "list"] -> {@plugins, 0} end)

      assert {:ok, "helm-unittest 1.1.2 is installed"} = Chart.setup(runner: CommandRunnerMock)
    end

    test "installs the pinned version, unverified because it is not signed" do
      CommandRunnerMock
      |> expect(:run, fn "helm", ["plugin", "list"] -> {"NAME\tVERSION\n", 0} end)
      |> expect(:run, fn "helm", args ->
        assert args == [
                 "plugin",
                 "install",
                 "https://github.com/helm-unittest/helm-unittest",
                 "--version",
                 "v1.1.2",
                 "--verify=false"
               ]

        {"Installed plugin: unittest\n", 0}
      end)

      assert {:ok, "installed helm-unittest 1.1.2"} = Chart.setup(runner: CommandRunnerMock)
    end

    test "replaces another version" do
      CommandRunnerMock
      |> expect(:run, fn "helm", ["plugin", "list"] -> {"unittest\t1.0.3\n", 0} end)
      |> expect(:run, fn "helm", ["plugin", "uninstall", "unittest"] -> {"", 0} end)
      |> expect(:run, fn "helm", ["plugin", "install" | _] -> {"", 0} end)

      assert {:ok, _message} = Chart.setup(runner: CommandRunnerMock)
    end

    test "reports a failed uninstall of another version instead of installing over it" do
      CommandRunnerMock
      |> expect(:run, fn "helm", ["plugin", "list"] -> {"unittest\t1.0.3\n", 0} end)
      |> expect(:run, fn "helm", ["plugin", "uninstall", "unittest"] ->
        {"permission denied\n", 1}
      end)

      assert {:error, message} = Chart.setup(runner: CommandRunnerMock)
      assert message =~ "uninstalling helm-unittest 1.0.3 failed"
      assert message =~ "permission denied"
    end

    test "reports a failed installation with helm's output" do
      CommandRunnerMock
      |> expect(:run, fn "helm", ["plugin", "list"] -> {"", 0} end)
      |> expect(:run, fn "helm", ["plugin", "install" | _] -> {"no route to host\n", 1} end)

      assert {:error, message} = Chart.setup(runner: CommandRunnerMock)
      assert message =~ "no route to host"
    end

    test "says how to install helm when it is missing" do
      expect(CommandRunnerMock, :run, fn "helm", _args -> {:error, :not_found} end)

      assert {:error, "`helm` is not installed. Run `asdf install` in this directory"} =
               Chart.setup(runner: CommandRunnerMock)
    end
  end

  # Stubs every tool the checks run with a passing result. `overrides` replaces one: a helm
  # subcommand by its leading arguments (`["lint" | :_]` matches any `helm lint …`), `:kubeconform`,
  # or `:docs` with the README helm-docs writes (by default the committed one).
  defp stub_tools(overrides \\ %{}) do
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
end
