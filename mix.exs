defmodule Ehos.MixProject do
  use Mix.Project

  def project do
    [
      app: :ehos,
      version: "0.27.0-dev",
      # The version CI tests and .tool-versions pins; `listeners` needs 1.18 at least.
      elixir: "~> 1.20",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps(),
      # Boundary turns module dependencies into compile warnings, and `--warnings-as-errors`
      # turns them into failures; without it `use Boundary` is only documentation.
      compilers: [:boundary, :phoenix_live_view] ++ Mix.compilers(),
      listeners: [Phoenix.CodeReloader],
      dialyzer: dialyzer(),
      test_coverage: test_coverage(),
      # test/apps holds applications of their own, which the cluster tests build into images; their
      # dependencies' tests are not ours.
      test_load_filters: [&test_file?/1],
      test_ignore_filters: [&String.starts_with?(&1, "test/apps/")]
    ]
  end

  defp test_file?(path),
    do: String.ends_with?(path, "_test.exs") and not String.starts_with?(path, "test/apps/")

  # Configuration for the OTP application.
  #
  # Type `mix help compile.app` for more information.
  def application do
    [
      mod: {Ehos.Application, []},
      extra_applications: [:logger, :runtime_tools]
    ]
  end

  def cli do
    [
      preferred_envs: [check: :test, precommit: :test, "ehos.conformance": :conformance]
    ]
  end

  defp dialyzer do
    [
      plt_local_path: "priv/plts",
      # ehos_diagrams is a dependency with `runtime: false`, which the PLT leaves out unless named.
      plt_add_apps: [:mix, :ex_unit, :ehos_diagrams],
      flags: [:error_handling, :extra_return, :missing_return, :unmatched_returns]
    ]
  end

  # The threshold is a floor that must not fall (CONTRIBUTING.md), raised as code gets tests.
  # Test-support modules are not product code, nor is the conformance build's code, which the
  # test build compiles and only CI's Conformance job runs (D-66, #1141).
  defp test_coverage do
    [
      summary: [threshold: 94],
      ignore_modules: [
        Ehos.ClusterBrowser,
        Ehos.ClusterCase,
        Ehos.DataCase,
        Ehos.Ehosctl,
        Ehos.ExitingHTTPProvider,
        Ehos.FakeKubernetes,
        Ehos.FirstDeployment,
        Ehos.Unboxed,
        EhosWeb.ConnCase,
        # Everything conformance/lib/ holds, which keeps these names to itself.
        ~r/\A(Mix\.Tasks\.)?Ehos\.Conformance(\.|\z)/
      ]
    ]
  end

  # Specifies which paths to compile per environment. D-66: the conformance build's clients, seed
  # and task, which a release never compiles; the test build compiles them too, so `mix check`
  # fails on a change that breaks them (#1141), though only `mix ehos.conformance` runs them.
  defp elixirc_paths(:test), do: ["lib", "test/support", "conformance/lib"]
  defp elixirc_paths(:conformance), do: ["lib", "conformance/lib"]
  defp elixirc_paths(_), do: ["lib"]

  # Specifies your project dependencies.
  #
  # Type `mix help deps` for examples and options.
  # D-92: the installation code, shared with `ehosctl`, from ehos-tools as `ehos_design` is, pinned
  # by the commit of its tag, `ehos_platform-v0.13.0`, whose CoreDNS rule leaves names with an
  # underscore to the server's resolver and whose cert-manager checks DNS-01 through the cluster's
  # resolver alone, with its HTTP-01 solver pinned by digest (#1195), whose Traefik reads only
  # `ehos-ingress` and `ehos-addresses` and serves an EHOS from 0.17.0 on (#846), whose `down`
  # lifts GCP's deletion protection (ehos-tools#430), which runs `kubectl` 1.37.1 and warns on a
  # cluster older than Kubernetes 1.37 (D-148, ehos-tools#528), and whose controllers beside EHOS
  # run as `system-cluster-critical`, with requests of their own (ehos-tools#500, ehos-tools#576).
  # `EHOS_PLATFORM_PATH=<an ehos-tools checkout>` takes it from there instead, for what runs on this
  # machine: the tests and `mix ehos.cluster`.
  # The image is built with the pin, so a change to the package that eh-os's code must follow is
  # released and pinned before the image builds with it, and CI tests the package as pinned;
  # mix.lock and the pin agree (test/ehos/dev/pins_test.exs).
  defp ehos_platform do
    case System.get_env("EHOS_PLATFORM_PATH") do
      path when is_binary(path) and path != "" ->
        {:ehos_platform, path: path |> Path.expand() |> Path.join("packages/ehos_platform")}

      _pinned ->
        {:ehos_platform, "~> 0.13.0",
         github: "EmpoweredHouse/ehos-tools",
         sparse: "packages/ehos_platform",
         ref: "4d9e88bc945d742cf92df8be25f6d7d1afa9e4a3"}
    end
  end

  defp deps do
    [
      {:bcrypt_elixir, "~> 3.0"},
      {:phoenix, "~> 1.8.0"},
      {:phoenix_ecto, "~> 4.5"},
      {:ecto_sql, "~> 3.13"},
      {:postgrex, ">= 0.0.0"},
      {:phoenix_html, "~> 4.1"},
      {:phoenix_live_reload, "~> 1.2", only: :dev},
      {:phoenix_live_view, "~> 1.1.0"},
      # #1023: an application's HTML, verified on request, is read as a browser reads it, with
      # lexbor's HTML5 parser; the tests read the console's pages with it too.
      {:lazy_html, "~> 0.1.13"},
      {:hammox, "~> 1.0", only: :test},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:sobelow, "~> 0.14", only: [:dev, :test], runtime: false},
      {:mix_audit, "~> 2.1", only: [:dev, :test], runtime: false},
      {:boundary, "~> 0.11", runtime: false},
      {:phoenix_live_dashboard, "~> 0.8.3"},
      {:esbuild, "~> 0.10", runtime: Mix.env() == :dev},
      {:tailwind, "~> 0.3", runtime: Mix.env() == :dev},
      {:heroicons,
       github: "tailwindlabs/heroicons",
       tag: "v2.2.0",
       sparse: "optimized",
       app: false,
       compile: false,
       depth: 1},
      # D-72: the EmpoweredHouse design system's tokens, its Tailwind and daisyUI layer, its fonts
      # and its mail layout (D-122), and (D-157) the EmpoweredHouse icon. Not on Hex: from
      # ehos-tools, which is private, pinned to the commit tagged `ehos_design-v0.6.0`.
      {:ehos_design, "~> 0.6.0",
       github: "EmpoweredHouse/ehos-tools",
       sparse: "packages/ehos_design",
       ref: "517ac921fd7f12c0bff5f55ddfd80d6fe7fea5dc"},
      # D-107, amended by D-153: the generator of the architecture's diagrams, shared from
      # ehos-tools (T-21), which reads this project's ehos_design and the vocabulary
      # Ehos.Dev.Diagrams gives it. Not on Hex: pinned to the commit tagged `ehos_diagrams-v0.2.0`.
      # Only `mix ehos.gen.diagrams` runs it, so the release never has it.
      {:ehos_diagrams, "~> 0.2.0",
       github: "EmpoweredHouse/ehos-tools",
       sparse: "packages/ehos_diagrams",
       ref: "2198050364cee447b66b010ac31dfd6df9c9262e",
       only: [:dev, :test],
       runtime: false},
      # D-123: the component that draws graph.v1 documents and joins domains into a landscape, the
      # same one an application's dashboard draws with. Not on Hex: from eh-os-contract, which is
      # private, pinned to the commit tagged `v0.13.0`, which releases it as 0.9.0. It carries the
      # schema of the format it draws, which Ehos.Landscape.Document reads from it (#701).
      {:eh_os_contract_graph, "~> 0.9.0",
       github: "EmpoweredHouse/eh-os-contract",
       sparse: "packages/eh_os_contract_graph",
       ref: "8baaf8a88db6d25a175be2ad8d01d76d8621e1c8"},
      ehos_platform(),
      {:swoosh, "~> 1.16"},
      # The SMTP adapter's transport (D-36).
      {:gen_smtp, "~> 1.3"},
      {:req, "~> 0.5"},
      # D-80: the people API is rate-limited per principal, in memory on each node.
      {:hammer, "~> 7.5"},
      {:telemetry_metrics, "~> 1.0"},
      {:telemetry_poller, "~> 1.0"},
      {:gettext, "~> 0.26"},
      {:jason, "~> 1.2"},
      # D-38: the canonical form of an application manifest (RFC 8785).
      {:jcs, "~> 0.2.0"},
      # D-33: credentials are Ed25519-signed JWTs, signed and checked with Joken over JOSE.
      {:joken, "~> 2.7"},
      # 1.11.13 at least: 1.11.12 has eight advisories (EEF-CVE-2026-65625 to EEF-CVE-2026-65632).
      {:jose, ">= 1.11.13 and < 2.0.0"},
      # D-64, D-66: the OpenID Connect provider's protocol core, behind EHOS's own endpoints and
      # stores, without attesto_phoenix. Pinned exactly: every upgrade is reviewed as EHOS's code.
      {:attesto, "== 2.1.0"},
      {:bandit, "~> 1.14"},
      {:logger_json, "~> 7.0"},
      {:bonny, "~> 1.5"},
      {:k8s, "~> 2.8"},
      # Reads deploy/k3d/ehos.yaml in `mix ehos.cluster`; already a dependency of k8s.
      {:yaml_elixir, "~> 2.12"},
      # D-51: `ehos.yaml` is read with yaml_elixir's parser directly, whose tokens show the anchors,
      # aliases and tags that are refused, and whose detailed tree keeps duplicate keys.
      {:yamerl, "~> 0.10"},
      # D-51: `ehos.yaml`'s JSON Schema is draft 2020-12, which JSV implements in full.
      {:jsv, "~> 0.26.2"}
    ]
  end

  # Aliases are shortcuts or tasks specific to the current project.
  # For example, to install project dependencies and perform other setup tasks, run:
  #
  #     $ mix setup
  #
  # See the documentation for `Mix` for more info on aliases.
  defp aliases do
    [
      setup: [
        "deps.get",
        "ehos.doctor",
        "ehos.chart.setup",
        "cmd docker compose up --detach --wait",
        "ecto.setup",
        "assets.setup",
        "assets.build"
      ],
      "ecto.setup": ["ecto.create", "ecto.migrate", "run priv/repo/seeds.exs"],
      "ecto.reset": ["ecto.drop", "ecto.setup"],
      test: ["ecto.create --quiet", "ecto.migrate --quiet", "test"],
      "assets.setup": ["tailwind.install --if-missing", "esbuild.install --if-missing"],
      "assets.build": ["tailwind ehos", "esbuild ehos"],
      "assets.deploy": [
        "tailwind ehos --minify",
        "esbuild ehos --minify",
        "phx.digest"
      ],
      # What CI runs. It changes nothing, so a failure means the code is wrong, not the machine.
      check: [
        "format --check-formatted",
        "deps.unlock --check-unused",
        "compile --force --warnings-as-errors",
        "ehos.gen.crds --check",
        "ehos.gen.ehos_yaml_doc --check",
        "ehos.gen.diagrams --check",
        "ehos.chart.check",
        "ehos.tofu.check",
        "ehos.docs.check",
        "credo --strict",
        "sobelow --config",
        "deps.audit",
        # Hex's own tasks are not loaded inside an alias, so this one runs as a separate command.
        "cmd mix hex.audit",
        "dialyzer",
        "test --cover --warnings-as-errors"
      ],
      # What a developer runs before pushing: format, then everything CI checks.
      precommit: ["format", "check"]
    ]
  end
end
