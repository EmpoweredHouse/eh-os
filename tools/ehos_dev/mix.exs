defmodule EhosDev.MixProject do
  use Mix.Project

  # D-159: eh-os's developer tools, the `mix ehos.*` tasks that only a developer or CI runs, as a
  # Mix project of their own. eh-os takes it as a path dependency in :dev and :test only, so its
  # tasks run from eh-os's root as before and a production build contains none of it.
  def project do
    [
      app: :ehos_dev,
      version: "0.1.0",
      elixir: "~> 1.20",
      elixirc_paths: elixirc_paths(Mix.env()),
      # One mix.lock and one deps/ with eh-os, so the tools and the product resolve each shared
      # dependency at one version; the build stays apart, since the tools compile without eh-os's
      # configuration.
      lockfile: "../../mix.lock",
      deps_path: "../../deps",
      deps: deps(),
      compilers: [:boundary] ++ Mix.compilers(),
      aliases: aliases(),
      dialyzer: dialyzer(),
      docs: docs(),
      test_coverage: test_coverage()
    ]
  end

  def application, do: [extra_applications: [:logger, :public_key]]

  def cli, do: [preferred_envs: [check: :test]]

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  # The tools' code reference, as eh-os's mix.exs builds its own: `mix docs --warnings-as-errors`
  # fails a doc that names a `Module.fun/1` its module does not have. The test build compiles
  # test/support too, whose mocks are the tests' own and stay plain code in the docs.
  defp docs do
    [
      main: "Ehos.Dev",
      # HTML alone, as eh-os's: the reference is a check, not a download, and a Markdown copy in
      # doc/ would be one more tree for `mix ehos.docs.check` to read.
      formatters: ["html"],
      source_url: "https://github.com/EmpoweredHouse/eh-os",
      source_url_pattern:
        "https://github.com/EmpoweredHouse/eh-os/blob/main/tools/ehos_dev/%{path}#L%{line}",
      filter_modules: fn _module, metadata -> tools_source?(metadata) end,
      skip_code_autolink_to: &String.match?(&1, ~r/Mock(\.|$)/)
    ]
  end

  defp tools_source?(%{source_path: path}),
    do: path |> to_string() |> Path.relative_to(__DIR__) |> String.starts_with?("lib/")

  defp tools_source?(_metadata), do: false

  defp dialyzer do
    [
      plt_local_path: "priv/plts",
      # A lockfile outside the project makes dialyxir take it for an umbrella's child and use the
      # parent's PLT; the tools build their own.
      no_umbrella: true,
      # ehos_diagrams is a dependency with `runtime: false`, which the PLT leaves out unless named.
      plt_add_apps: [:mix, :ex_unit, :ehos_diagrams],
      flags: [:error_handling, :extra_return, :missing_return, :unmatched_returns]
    ]
  end

  # The threshold is a floor that must not fall (CONTRIBUTING.md), raised as code gets tests. The
  # mocks are the tests' own. The tools stood at 90% when they moved here (D-159).
  defp test_coverage do
    [
      summary: [threshold: 90],
      ignore_modules: [
        Ehos.Dev.ClockMock,
        Ehos.Dev.CommandRunnerMock,
        Ehos.Dev.EnvironmentMock,
        Ehos.Dev.LicensingPlaces.CompilerMock,
        # D-247: compiles eh-os with the tracer, which only eh-os's own `mix check` runs; a test of
        # the tools would compile the tools again inside their own run.
        Ehos.Dev.LicensingPlaces.CompilerImpl,
        # The clients of `mix ehos.reference_usage`, which run only against the reference
        # installation, as eh-os leaves out the support of its cluster tests (#952).
        Ehos.Dev.ReferenceUsage.Browser,
        Ehos.Dev.ReferenceUsage.Console,
        Ehos.Dev.ReferenceUsage.Scenario,
        Ehos.Dev.ReferenceUsage.Terminal,
        Ehos.Dev.ReferenceUsage.Traffic,
        # The collector in Docker, which only the tests tagged `:server_logs` run, on their own.
        Ehos.Dev.ServerCollector
      ]
    ]
  end

  # D-92: the installation code, shared with `ehosctl`, from ehos-tools as `ehos_design` is, pinned
  # by the commit of its tag, `ehos_platform-v0.32.0`, whose `K3d.start/2` stops the cluster's own load
  # balancer or registry when it holds the address k3d fixed for the node, and refuses, naming it,
  # when another container holds it (#3040), whose `Install.server/1` installs `local` for
  # `ehosctl local` (D-268, #3003), which eh-os does not call, whose runner gives a program it starts
  # `GHCR_TOKEN`, `SMTP_PASSWORD` and `GITHUB_APP_CLIENT_SECRET` only when the caller passes them
  # (ehos-tools#1829, ehos-tools#1834; the server check passes `GHCR_TOKEN` to ehosctl), whose
  # cert-manager limit is 304Mi, 130% of its peak with 1000 certificates issued again at once
  # (#2951, ehos-tools#1808), which asks for public_sufx 0.10 (#2973), whose `Install.what_runs/1`
  # reads what runs without the revisions after it, as the server check's upgrade does
  # (ehos-tools#1795), whose install gives
  # cert-manager, trust-manager
  # and CloudNativePG a memory limit and warns on nodes below `Install.minimum_server/0` (#952),
  # whose `Install.delete_external_secret/3`
  # deletes a database's Secret only at the version read, which the Secret delete test shows
  # (#2658), whose Traefik writes its access log as JSON with no header or query string (D-244,
  # ehos-tools#1680), whose Traefik bounds the connections of one
  # client address and of all together (D-229, #2470), whose `up` keeps the named SSH entries of
  # `ssh_from.json`, replaces those without a name with `:ssh_from` when given, and refuses a new
  # public address without `move_address: true` (ehos-tools#1413, ehos-tools#1378): eh-os calls
  # none of these itself, since the Server check's `up` is the pinned ehosctl's
  # (`Ehos.Dev.Ehosctl`), which ships them, whose local CA certifies `mcp.<host>` for EHOS's MCP
  # server (ehos-tools#1426), which gives a warning as a head and an
  # explanation and a program's output apart from a wait's sentence (ehos-tools#1076), whose
  # failed program is an
  # `EhosPlatform.Failure` with what it printed apart, whose `:progress` gets the events of
  # `EhosPlatform.Report`, which `Ehos.Dev.Progress` prints (#1760), whose `Install.chart/2` gives
  # `ehos-data`, where the keeper runs, the pull credential of a release's image (D-171) and takes
  # the values file that sizes the local cluster's instance `shared` (#1158), whose
  # `EhosPlatform.Move` the move test runs (D-158, #1301), which installs with public certificates
  # and whose
  # `EhosPlatform.PublicCertificates` the Pebble test runs (D-158, #1236), whose CoreDNS rule
  # leaves names with an underscore to the server's resolver and whose cert-manager checks DNS-01
  # through the cluster's resolver alone, with its HTTP-01 solver pinned by digest (#1195), whose Traefik reads only
  # `ehos-ingress` and `ehos-addresses` and serves an EHOS from 0.17.0 on (#846), whose `down`
  # lifts GCP's deletion protection (ehos-tools#430), which runs `kubectl` 1.37.1 and warns on a
  # cluster older than Kubernetes 1.37 (D-148, ehos-tools#528), and whose controllers beside EHOS
  # run as `system-cluster-critical`, with requests of their own (ehos-tools#500, ehos-tools#576).
  # `EHOS_PLATFORM_PATH=<an ehos-tools checkout>` takes it from there instead, for what runs on this
  # machine: the tests and `mix ehos.cluster`. A relative path is read from eh-os's root, since Mix
  # evaluates this file from tools/ehos_dev.
  # The release image no longer has it (D-159); CI tests the package as pinned, and mix.lock and
  # the pin agree (tools/ehos_dev/test/ehos/dev/pins_test.exs).
  defp ehos_platform do
    case System.get_env("EHOS_PLATFORM_PATH") do
      path when is_binary(path) and path != "" ->
        {:ehos_platform,
         path:
           path
           |> Path.expand(Path.expand("../..", __DIR__))
           |> Path.join("packages/ehos_platform")}

      _pinned ->
        {:ehos_platform, "~> 0.32.0",
         github: "EmpoweredHouse/ehos-tools",
         sparse: "packages/ehos_platform",
         ref: "836d24d1124172a254c7b53c72d2f95e978cdcb5"}
    end
  end

  # D-159: what the tools run with says no `only:`, since eh-os takes the whole of ehos_dev in :dev
  # and :test only. What only the tools' own gate runs says `only:`: Mix leaves a dependency's :dev
  # and :test dependencies out of the project that takes it.
  defp deps do
    [
      ehos_platform(),
      # D-107, amended by D-153: the generator of the architecture's diagrams, shared from
      # ehos-tools (T-21), which reads the host's ehos_design and the vocabulary Ehos.Dev.Diagrams
      # gives it. Not on Hex: pinned to the commit tagged `ehos_diagrams-v0.3.0`.
      {:ehos_diagrams, "~> 0.3.0",
       github: "EmpoweredHouse/ehos-tools",
       sparse: "packages/ehos_diagrams",
       ref: "6cd81042a4bbfa14088eda4973df701f9fe8621a",
       runtime: false},
      # D-72: what ehos_diagrams skins a diagram with. eh-os's mix.exs pins it for the console at
      # the same ref (tools/ehos_dev/test/ehos/dev/pins_test.exs), and Renovate moves the two
      # together.
      {:ehos_design, "~> 0.9.1",
       github: "EmpoweredHouse/ehos-tools",
       sparse: "packages/ehos_design",
       ref: "3a2d61d6454eb1319ff395ac4f08ebf3ac710790"},
      {:boundary, "~> 0.11", runtime: false},
      {:jason, "~> 1.2"},
      {:req, "~> 0.5"},
      # #952: the LiveView socket `mix ehos.reference_usage`'s people hold open in the console. It
      # is in eh-os's mix.lock already, at the version eh-os's own dependencies take.
      {:mint_web_socket, "~> 1.0"},
      # #952: the data session's queries `mix ehos.reference_usage` sends through the gateway, as
      # eh-os itself takes it.
      {:postgrex, "~> 0.22"},
      # Reads the chart's values in `mix ehos.cluster`, and maturity.yml.
      {:yaml_elixir, "~> 2.13"},
      {:hammox, "~> 1.0", only: :test},
      {:credo, "~> 1.7", only: :test, runtime: false},
      {:dialyxir, "~> 1.4", only: :test, runtime: false},
      {:ex_doc, "~> 0.40.4", only: [:dev, :test], runtime: false},
      {:sobelow, "~> 0.14", only: :test, runtime: false}
    ]
  end

  # What eh-os's `mix check` runs here (D-27): the tools' own gate, with eh-os's credo rules and
  # sobelow's as .sobelow-conf beside this file gives them.
  defp aliases do
    [
      check: [
        "compile --force --warnings-as-errors",
        "credo --strict --config-file ../../.credo.exs",
        "docs --warnings-as-errors",
        "sobelow --config",
        "dialyzer",
        "test --cover --warnings-as-errors"
      ]
    ]
  end
end
