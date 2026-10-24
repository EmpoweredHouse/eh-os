defmodule Ehos.MixProject do
  use Mix.Project

  def project do
    [
      app: :ehos,
      version: "0.21.0-dev",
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
      test_ignore_filters: [&String.starts_with?(&1, "test/apps/")],
      # Advisories `mix hex.audit` lets pass, each with why it does not reach EHOS; remove one as
      # soon as its package has a release that fixes it.
      hex: [
        # Bandit's HTTP/2 stack, where a trickle of WINDOW_UPDATE frames pins a stream's process.
        # EHOS serves HTTP/1.1 alone, on the endpoint and the probes' listener
        # (`http_2_options: [enabled: false]`, config/config.exs), so the stack never runs.
        # Remove once a Bandit release after 1.12.5 fixes it (#492).
        #
        # Bandit's HTTP/1 request target, whose authority a client may set to choose `conn.host`
        # and `conn.port`. EHOS acts on neither: redirects go to the configured host
        # (EhosWeb.Plugs.ForceSSL), sockets' origins are checked against it, and URLs are built
        # from the endpoint's configuration; Plug.SSL's own exclusion of localhost, which a plain
        # `Host` header reaches as well, is the one place it looks. Bandit 1.13.0 fixes both
        # advisories, but answers every
        # refusal of Plug.Parsers with 500, since Plug raises it without the conn the body was
        # read into and 1.13 refuses a stale conn. Remove once Plug or Phoenix answers a parser's
        # refusal on the conn Bandit last returned, and Bandit is bumped (#510).
        ignore_advisories: ["EEF-CVE-2026-105659", "EEF-CVE-2026-105660"]
      ]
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
      extra_applications: [:logger, :runtime_tools, xmerl: :optional]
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
      plt_add_apps: [:mix, :ex_unit, :xmerl],
      flags: [:error_handling, :extra_return, :missing_return, :unmatched_returns]
    ]
  end

  # The threshold is a floor that must not fall (CONTRIBUTING.md), raised as code gets tests.
  # Test-support modules are not product code.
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
        EhosWeb.ConnCase
      ]
    ]
  end

  # Specifies which paths to compile per environment.
  defp elixirc_paths(:test), do: ["lib", "test/support"]
  # D-66: the conformance build's clients, which no other build compiles.
  defp elixirc_paths(:conformance), do: ["lib", "conformance/lib"]
  defp elixirc_paths(_), do: ["lib"]

  # Specifies your project dependencies.
  #
  # Type `mix help deps` for examples and options.
  # D-92: the installation code, shared with `ehosctl`, from ehos-tools as `ehos_design` is, pinned
  # by the commit of its tag, `ehos_platform-v0.11.0`, whose Traefik reads only `ehos-ingress` and
  # `ehos-addresses` and serves an EHOS from 0.17.0 on (#846), and whose `down` lifts GCP's
  # deletion protection (ehos-tools#430). `EHOS_PLATFORM_PATH=<an ehos-tools checkout>`
  # takes it from there instead, for what runs on this machine: the tests and `mix ehos.cluster`.
  # The image is built with the pin, so a change to the package that eh-os's code must follow is
  # released and pinned before the image builds with it, and CI tests the package as pinned;
  # mix.lock and the pin agree (test/ehos/dev/pins_test.exs).
  defp ehos_platform do
    case System.get_env("EHOS_PLATFORM_PATH") do
      path when is_binary(path) and path != "" ->
        {:ehos_platform, path: path |> Path.expand() |> Path.join("packages/ehos_platform")}

      _pinned ->
        {:ehos_platform, "~> 0.11.0",
         github: "EmpoweredHouse/ehos-tools",
         sparse: "packages/ehos_platform",
         ref: "533470b73bdd8145126e0df43e989500a33d33dc"}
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
      {:lazy_html, ">= 0.1.0", only: :test},
      {:mox, "~> 1.2", only: :test},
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
      # D-72: the EmpoweredHouse design system's tokens, its Tailwind and daisyUI layer and its
      # fonts. Not on Hex: from ehos-tools, which is private, pinned to the commit tagged
      # `ehos_design-v0.2.0`, which carries the listbox's components (D-86).
      {:ehos_design, "~> 0.2.0",
       github: "EmpoweredHouse/ehos-tools",
       sparse: "packages/ehos_design",
       ref: "ca48a79808e1a05a07bd4c0794cd535eb6cf9eb6"},
      # D-123: the component that draws graph.v1 documents and joins domains into a landscape, the
      # same one an application's dashboard draws with. Not on Hex: from eh-os-contract, which is
      # private, pinned to the commit of EmpoweredHouse/eh-os-contract#412, after the one tagged
      # `v0.9.0` that releases it as 0.6.0, for the box it draws for every domain (#900); moved to
      # that pull request's commit on main once it is merged, then to the next release. It carries the
      # schema of the format it draws, which Ehos.Landscape.Document reads from it (#701).
      {:eh_os_contract_graph, "~> 0.6.0",
       github: "EmpoweredHouse/eh-os-contract",
       sparse: "packages/eh_os_contract_graph",
       ref: "c8f4cadb813aefbc1f8dc6549d8aeef3e651e42b"},
      ehos_platform(),
      {:swoosh, "~> 1.16"},
      # The SMTP adapter's transport (D-36).
      {:gen_smtp, "~> 1.3"},
      # D-122: the HTML of EHOS's mail is written in HEEx, and premailex moves its stylesheet into
      # inline styles, reading the HTML with Floki, which is plain Elixir.
      {:premailex, "~> 1.0"},
      # D-140: an application's own HTML is cleaned before EHOS sends it: scripts, forms, frames,
      # event attributes and javascript: links removed, what mail clients render kept.
      {:html_sanitize_ex, "~> 1.5"},
      {:floki, "~> 0.38"},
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
      {:jose, "~> 1.11"},
      # D-64, D-66: the OpenID Connect provider's protocol core, behind EHOS's own endpoints and
      # stores, without attesto_phoenix. Pinned exactly: every upgrade is reviewed as EHOS's code.
      {:attesto, "== 2.1.0"},
      {:bandit, "~> 1.5"},
      {:logger_json, "~> 7.0"},
      {:bonny, "~> 1.5"},
      {:k8s, "~> 2.8"},
      # Reads deploy/k3d/ehos.yaml in `mix ehos.cluster`; already a dependency of k8s.
      {:yaml_elixir, "~> 2.12"},
      # D-51: `ehos.yaml` is read with yaml_elixir's parser directly, whose tokens show the anchors,
      # aliases and tags that are refused, and whose detailed tree keeps duplicate keys.
      {:yamerl, "~> 0.10"},
      # D-51: `ehos.yaml`'s JSON Schema is draft 2020-12, which JSV implements in full.
      {:jsv, "~> 0.25.0"}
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
