defmodule Ehos.MixProject do
  use Mix.Project

  def project do
    [
      app: :ehos,
      version: "0.50.0",
      # The version CI tests and .tool-versions pins; `listeners` needs 1.18 at least.
      elixir: "~> 1.20",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      aliases: aliases(),
      deps: deps(),
      # D-257 (#2828): two advisories of cloak and cloak_ecto, which have no fixed release, are in
      # modules EHOS does not call: the AES-CTR cipher and the PBKDF2 field. The vault of second
      # factors uses AES-GCM alone (`Ehos.Accounts.SecondFactor.Vault`). Remove an entry once a
      # release fixes it; never keep it if code starts to use either module.
      hex: [ignore_advisories: ["EEF-CVE-2026-95105", "EEF-CVE-2026-94206"]],
      # Boundary turns module dependencies into compile warnings, and `--warnings-as-errors`
      # turns them into failures; without it `use Boundary` is only documentation.
      compilers: [:boundary, :phoenix_live_view] ++ Mix.compilers(),
      listeners: [Phoenix.CodeReloader],
      dialyzer: dialyzer(),
      docs: &docs/0,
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
      preferred_envs: [
        check: :test,
        precommit: :test,
        "ehos.conformance": :conformance,
        # Compiled as `mix check` compiles, in the build the tests use.
        "ehos.gen.licensing_places": :test
      ]
    ]
  end

  # The code's reference, which `mix check` builds with `--warnings-as-errors`: a doc fails that names
  # a hidden module, or, as `Module.fun/1`, a function that a documented module does not have, keeps
  # private or hides (#1405). ExDoc says nothing of a module that is gone, nor of a `fun/1` named
  # without its module: they show as code, with no link. The test build compiles test/support too,
  # which is not EHOS's code: its modules stay out of the reference, and a doc in lib/ that names
  # one, such as a mock or `Ehos.DataCase`, shows the name as code rather than a link.
  defp docs do
    [
      main: "Ehos",
      # HTML alone: the reference is a check here, not a download, and its Markdown copy in doc/
      # would be one more tree for `mix ehos.docs.check` to read.
      formatters: ["html"],
      source_url: "https://github.com/EmpoweredHouse/eh-os",
      filter_modules: fn _module, metadata -> product_source?(metadata) end,
      groups_for_modules: Enum.map(source_directories(), &{&1, in_directory(&1)}),
      skip_code_autolink_to: &test_support_reference?/1
    ]
  end

  defp product_source?(%{source_path: path}), do: under?(path, "lib")
  defp product_source?(_metadata), do: false

  # The sidebar's groups are the directories themselves, so a new context gets its group with no
  # list to keep. A module goes to the first group that matches: the two parents come last and take
  # what has no directory of its own.
  defp source_directories do
    parents = ["lib/ehos", "lib/ehos_web"]

    directories =
      for parent <- parents,
          path <- Path.wildcard(Path.join([__DIR__, parent, "*"])),
          File.dir?(path),
          do: Path.relative_to(path, __DIR__)

    directories ++ parents
  end

  # `lib/ehos/audit.ex` is the front of the context in `lib/ehos/audit/`, and belongs with it.
  defp in_directory(dir) do
    fn
      %{source_path: path} ->
        under?(path, dir) or Path.relative_to(to_string(path), __DIR__) == dir <> ".ex"

      # ExDoc groups a module before `filter_modules` drops it.
      _metadata ->
        false
    end
  end

  # A reference is `Module`, `Module.fun/1`, `t:Module.type/0` or `c:Module.callback/1`.
  defp test_support_reference?(reference) do
    with [_, name] <- Regex.run(~r/^(?:[a-z]:)?((?:[A-Z]\w*)(?:\.[A-Z]\w*)*)/, reference),
         module = Module.concat([name]),
         {:module, ^module} <- Code.ensure_loaded(module) do
      # A Mox mock is compiled from Mox's own source, and says what it mocks.
      function_exported?(module, :__mock_for__, 0) or
        under?(module.module_info(:compile)[:source], "test")
    else
      _not_loaded -> false
    end
  end

  defp under?(nil, _dir), do: false

  defp under?(path, dir),
    do: path |> to_string() |> Path.relative_to(__DIR__) |> String.starts_with?(dir <> "/")

  defp dialyzer do
    [
      plt_local_path: "priv/plts",
      plt_add_apps: [:mix, :ex_unit],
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
        # Support of the cluster tests, which run only against a cluster, in CI's Cluster job.
        Ehos.ClusterAcme,
        Ehos.ClusterBrowser,
        Ehos.ClusterBusSuite,
        Ehos.ClusterCase,
        Ehos.ClusterEvents,
        Ehos.ClusterLedgerSignIn,
        Ehos.ClusterMcp,
        Ehos.ClusterNatsStreams,
        Ehos.ClusterPages,
        Ehos.ClusterRelease,
        Ehos.ClusterSessionRoles,
        Ehos.ClusterTemplateEntries,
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
  defp deps do
    [
      {:bcrypt_elixir, "~> 3.0"},
      # D-257: the codes from an app (RFC 6238), and the secret of a phone encrypted in its column.
      {:nimble_totp, "~> 1.0"},
      {:cloak_ecto, "~> 1.3"},
      # D-257: the QR code of a phone's secret, drawn as an SVG on the server.
      {:eqrcode, "~> 0.3.0"},
      # D-257: passkeys (WebAuthn): the check of a registration and of each assertion.
      {:wax_, "~> 0.7.2"},
      # The public keys of passkeys are kept as CBOR (Ehos.Accounts.SecondFactor.CoseKey).
      {:cbor, "~> 1.0"},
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
      # #1403: properties, for the code whose inputs come from outside: ehos.yaml, quotas, the
      # names EHOS derives and the audit record's bound.
      {:stream_data, "~> 1.4", only: :test},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:sobelow, "~> 0.14", only: [:dev, :test], runtime: false},
      {:mix_audit, "~> 2.1", only: [:dev, :test], runtime: false},
      {:ex_doc, "~> 0.40.4", only: [:dev, :test], runtime: false},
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
      # ehos-tools, pinned to the commit tagged `ehos_design-v0.9.1`.
      {:ehos_design, "~> 0.9.1",
       github: "EmpoweredHouse/ehos-tools",
       sparse: "packages/ehos_design",
       ref: "3a2d61d6454eb1319ff395ac4f08ebf3ac710790"},
      # D-180: the data tunnel's wire (D-179), which the data gateway and `ehosctl` share. Not on
      # Hex: from ehos-tools, pinned to the commit tagged `ehos_tunnel-v0.2.1`.
      {:ehos_tunnel, "~> 0.2.1",
       github: "EmpoweredHouse/ehos-tools",
       sparse: "packages/ehos_tunnel",
       ref: "d72ecd4953e699e7cfe9f2dc74e176d24c73772d"},
      # D-206, D-210: an application's adapter to its bus proxy, which the Cluster job runs
      # `EhosContract.Bus.Suite` through (test/cluster/bus_suite_test.exs). Not on Hex: from
      # ehos-tools, pinned to the commit tagged `ehos_bus-v0.1.0`. Its `ehos_contract` comes with
      # it, in :test alone.
      {:ehos_bus, "~> 0.1.0",
       github: "EmpoweredHouse/ehos-tools",
       sparse: "packages/ehos_bus",
       ref: "4b0f14aeb613dc1cdf62170096e425bfb59f377e",
       only: :test},
      # D-159: eh-os's developer tools, the `mix ehos.*` tasks that only a developer or CI runs, with
      # the installation code (D-92) and the diagrams' generator (D-153) they use. A path dependency
      # in :dev and :test only, so its tasks run from this root and the release never has them.
      {:ehos_dev, path: "tools/ehos_dev", only: [:dev, :test]},
      # D-123: the component that draws graph.v1 documents and joins domains into a landscape, the
      # same one an application's dashboard draws with. Not on Hex: from ehos_contract. It carries
      # the schema of the format it draws, which Ehos.Landscape.Document reads from it (#701).
      # D-EI: pinned to the head of the pull request that adds the business description the domain
      # feed writes (`EhosContract.GraphRenderer.Business`, ehos_contract#809), not merged or
      # released yet: its version is 0.15.0, the last release, which has no such description. Moved
      # to its merge commit on main once it is merged.
      {:ehos_contract_graph, "~> 0.15.0",
       github: "EmpoweredHouse/ehos_contract",
       sparse: "packages/ehos_contract_graph",
       ref: "496d56a110e2d1aa99f46421f9d953cc7e44b0a2"},
      {:swoosh, "~> 1.16"},
      # The SMTP adapter's transport (D-36).
      {:gen_smtp, "~> 1.3"},
      {:req, "~> 0.5"},
      # D-155 (#1371): a mapped domain under a public suffix is refused, from the Public Suffix List
      # with its private section, which each release of the library carries and Dependabot updates.
      # The same library ehos_platform's installer refuses one with.
      # 0.10.20261223 is the first release that Hex has not retired since 0.7: the 0.8 and 0.9
      # releases raise an error on some invalid UTF-8 (#2966). ehos_platform still asks for
      # `~> 0.8.20261106`; `override: true` goes once it allows 0.10 (#2973).
      {:public_sufx, "~> 0.10.20261223", override: true},
      # D-155: a domain is kept as its IDNA A-label; already a dependency of public_sufx.
      # EEF-CVE-2026-117678: idna before 8.0.0 Punycode-decodes a label before it checks the
      # 63-octet limit, so one long label costs seconds of CPU (#1735). JSV and swoosh
      # still ask for idna 7, and work with 8; `override: true` goes once both allow 8.
      {:idna, "~> 8.0", override: true},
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
      {:attesto, "== 2.32.0"},
      # D-214: the MCP Inspector's page calls the token, metadata and revocation endpoints from a
      # loopback origin; CORS headers only there, never with credentials.
      {:cors_plug, "~> 3.0"},
      {:bandit, "~> 1.14"},
      # D-194: the data relay's TCP listener; already a dependency of bandit.
      {:thousand_island, "~> 1.6"},
      {:logger_json, "~> 7.0"},
      {:bonny, "~> 1.5"},
      {:k8s, "~> 2.8"},
      # D-206: the operator talks to NATS JetStream with the client the NATS project keeps.
      {:gnat, "~> 1.20"},
      # The nkeys gnat signs with: the reference the operator's own keys are tested against.
      {:nkeys, "~> 0.3.1"},
      # The tests read the chart's values and CI's workflows with it; already a dependency of k8s.
      {:yaml_elixir, "~> 2.13"},
      # D-51: `ehos.yaml` is read with yaml_elixir's parser directly, whose tokens show the anchors,
      # aliases and tags that are refused, and whose detailed tree keeps duplicate keys.
      {:yamerl, "~> 0.10"},
      # D-51: `ehos.yaml`'s JSON Schema is draft 2020-12, which JSV implements in full.
      {:jsv, "~> 0.26.2"},
      # D-214: the `mcp` role's protocol, Streamable HTTP for the stateless protocol of 2026-07-28.
      # Pinned exactly, at 0.x: the newest release on 4 December 2026 (eh-os#2095).
      {:phantom_mcp, "== 0.9.0"},
      # D-214: the `mcp` role's caches, each with a bound on its entries and a lifetime per entry.
      {:cachex, "~> 4.1"}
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
        # D-247: each place that checks an Enterprise feature, from a forced compilation traced in a
        # VM of its own, where no module is loaded yet to be compiled again.
        "cmd mix ehos.gen.licensing_places --check",
        "ehos.chart.check",
        "ehos.tofu.check",
        "ehos.docs.check",
        "credo --strict",
        # The code's reference: a doc that names a `Module.fun/1` its module does not have fails.
        "docs --warnings-as-errors",
        "sobelow --config",
        "deps.audit",
        # Hex's own tasks are not loaded inside an alias, so this one runs as a separate command.
        "cmd mix hex.audit",
        # The ledger, which the cluster tests deploy, locks its own versions (#2598). Hex's audit
        # reads the fetched dependencies; `--check-locked` fails rather than change the lock.
        "cmd --cd test/apps/ledger mix do deps.get --check-locked + hex.audit",
        "dialyzer",
        # D-159: the developer tools' own gate, in their project (tools/ehos_dev/mix.exs).
        "cmd --cd tools/ehos_dev mix check",
        "test --cover --warnings-as-errors"
      ],
      # What a developer runs before pushing: format, then everything CI checks.
      precommit: ["format", "check"]
    ]
  end
end
