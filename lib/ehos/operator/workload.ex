defmodule Ehos.Operator.Workload do
  @moduledoc """
  Builds the Kubernetes manifests the operator makes for a deployment's workload (D-55, D-56). The
  governance plane copied what it needs from the manifest it validated into the `EhosDeployment`'s
  spec: the image by digest, the entries it serves and which of them EHOS exposes, where it is
  probed, and the command that migrates its schema. The operator never reads a manifest.

  For application `ledger` in environment `production`, serving `web` publicly and `api` inside
  the installation, in `ehos-env-production`:

    * the `Deployment` `ledger`, one replica of the image by digest, run as a numeric user, probed
      on its health port, rolled out without taking the running copy down first
      (`maxUnavailable: 0`) and reported stalled after three minutes, with an init container that
      runs `migrate` as the schema's owner;
    * a `Service` per entry: `ledger` for `web`, `ledger-api` for `api`;
    * an address per public entry, in `ehos-addresses`, the namespace every environment's
      addresses share: an `ExternalName` Service naming the entry's Service and an `Ingress` to it,
      with one host: `ledger.production.<domain>` for `web`, `ledger-<entry>.production.<domain>`
      for another, carrying the installation's class and annotations and, when it asks for one, a
      certificate for that host;
    * for each domain of the company's own the governance plane mapped to a public entry, an
      `Ingress` in `ehos-addresses` named after the domain, with that one host, to the entry's
      address, under a certificate for the domain in `ehos-tls-<domain>`; the entry's canonical
      `Ingress` is withdrawn once the mapping is switched and its rollout complete, and `PHX_HOST`
      is the domain while the mapping of the entry it names is switched;
    * the rule that admits the ingress controller to the public entries' ports, and nothing else,
      since an environment denies all ingress otherwise;
    * `SECRET_KEY_BASE`, generated once and kept in the namespace;
    * `EHOS_SIGN_IN_ABSOLUTE` and `EHOS_SIGN_IN_IDLE`, how long a sign-in to an application lasts
      on this installation, in seconds;
    * when its spec has `signIn`, because its manifest declares `sign_in`, so it is a client of
      sign-in, or `people: read` or `mail`, because its manifest's `needs` asks to read the people
      or to send mail, its client key: an Ed25519 key pair generated once and kept in the
      namespace, the private JWK mounted into the serving container, whose public half the
      operator reports in the deployment's status, and, with `signIn` only, the addresses of the
      other applications its pages call, `EHOS_SIGN_IN_APPLICATIONS`;
    * when its spec has `secrets`, because its manifest declares them, one immutable Secret
      `ehos-secrets-<application>-<hash>` holding each at the version the governance plane
      resolved, read from OpenBao, and each given to the serving container as its name in upper
      case.

  The workload is given exactly what D-56 lists, the secret values from Secrets: the runtime
  role's `DATABASE_URL` to the serving container, the owner's to the migration, each with a
  `POOL_SIZE` that fits that role's connection limit and a `DATABASE_CHANNEL_BINDING`: `require`
  on a data instance, the entry's value on a database outside the installation (D-240). The
  migration and the seed are given no secret of the application's, and in place of
  `SECRET_KEY_BASE` a fixed text that is not a key. The health port is on no `Service`.

  Every object carries the managed-by label, which the admission policies recognise, and the
  environment's and application's labels, by which the operator finds them again.
  """

  alias Ehos.Cluster.{Quantity, Room, SecretStore}
  alias Ehos.Cluster.V1Alpha1.EhosDeployment
  alias Ehos.Operator.{Binding, BusProxy, Environment}

  # An address's host's first label, and the uid of the namespace of the environment it was made
  # for, by which it is found again and no environment made again under its name is given it.
  @host_label "ehos.empowered.house/host"
  # D-155 (#1250): on a mapping's Ingress, which the operator's admission policy holds to its domain.
  @mapped "ehos.empowered.house/mapped"
  # A mapped domain as the governance plane keeps it, the definition's pattern: lowercase A-labels,
  # no trailing dot, at least two labels. Anchored at the text's very end, since PCRE's `$` also
  # matches before a final newline, which the API server's RE2 does not; a pattern that lost an
  # anchor fails to compile here.
  "^" <> anchored = EhosDeployment.mapped_domain_pattern()
  {unanchored, "$"} = String.split_at(anchored, -1)
  @mapped_domain Regex.compile!("\\A" <> unanchored <> "\\z")
  @namespace_uid "ehos.empowered.house/namespace-uid"
  # D-135 (#918): each application's egress proxy, one for each environment, apart from every
  # environment, so its own rule admits only its application's pods.
  @egress "ehos-egress"
  # D-175: the most callers a utility service's spec names.
  @max_callers Ehos.Cluster.max_callers()
  @proxy_port 3128
  # A host outside the installation, as the definition's own pattern has it (D-135): a name, never
  # an address or a pattern.
  @egress_host ~r/\A([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}\z/

  @enforce_keys [:application, :environment, :image, :serves, :health, :migrate, :binding]
  defstruct @enforce_keys ++
              [
                sign_in: nil,
                people: nil,
                mail: nil,
                compute: nil,
                seed: nil,
                secrets: [],
                egress: [],
                domains: [],
                environment_type: nil,
                kind: :application,
                calls: [],
                callers: [],
                events: false
              ]

  @typedoc "An endpoint the workload listens on, and whether EHOS exposes it."
  @type serve :: %{name: String.t(), port: 1024..65_535, public: boolean()}

  @typedoc "Where the workload is probed: a port never exposed, and two HTTP paths."
  @type health :: %{port: 1024..65_535, ready: String.t(), live: String.t()}

  @typedoc """
  What a workload that signs people in declared (D-69): the other applications its pages call.
  """
  @type sign_in :: %{applications: [String.t()]}

  @typedoc """
  The application's seed in an ephemeral environment (D-98): its command, and the seed profile its
  environment's template named, if any.
  """
  @type seed :: %{command: [String.t()], profile: String.t() | nil}

  @typedoc """
  A secret the workload is given (D-99): its name, and the version of the value at `path` in
  OpenBao the governance plane resolved it to.
  """
  @type secret :: %{
          name: String.t(),
          path: String.t(),
          version: pos_integer(),
          version_id: String.t() | nil
        }

  @typedoc """
  The CPU and memory the workload's containers ask for (D-143), each a quantity, or nil for the
  `LimitRange`'s default.
  """
  @type compute :: %{cpu: String.t() | nil, memory: String.t() | nil}

  @typedoc """
  A domain of the company's own mapped to a public entry (D-155): the entry, the domain, whether
  the governance plane marked it switched, so the workload runs at the domain, and whether it is
  removing it, so the entry's canonical address serves again.
  """
  @type mapping :: %{
          entry: String.t(),
          name: String.t(),
          switched: boolean(),
          removing: boolean()
        }

  @typedoc """
  A utility service the workload may call, its service agreement holding (D-175): the service, and
  the entry it is called on with the entry's own port, which its address does not carry.
  """
  @type call :: %{service: String.t(), entry: String.t(), port: 1024..65_535}

  @typedoc "A host outside the installation the workload reaches, on its port (D-135)."
  @type egress :: {String.t(), 1..65_535}

  @typedoc """
  A deployment's workload: its application and environment, the image by digest, what it serves,
  where it is probed, the migrate command (empty when none runs), its data binding, if any,
  whether it signs people in, whether it reads the people (D-81), its seed, if it is seeded
  (D-98), the secrets it is given, sorted by name (D-99), the hosts outside the installation it
  reaches through its proxy, sorted (D-135), the CPU and memory it asks for (D-143), and the
  domains mapped to its entries, from the spec the governance plane last wrote (D-155), whether
  it is an application or a utility service, the utility services it may call, and, for a utility
  service, the applications that may call it (D-175); whether it publishes or subscribes to events
  (D-206); and its
  environment's type, which the operator reads from the `EhosEnvironment`, never the deployment's
  spec, and its pods' `PriorityClass` follows (D-143).
  """
  @type t :: %__MODULE__{
          application: String.t(),
          environment: String.t(),
          image: String.t(),
          serves: [serve()],
          health: health(),
          migrate: [String.t()],
          binding: Binding.t() | nil,
          sign_in: sign_in() | nil,
          people: :read | nil,
          mail: :internal | :external | nil,
          compute: compute() | nil,
          seed: seed() | nil,
          secrets: [secret()],
          egress: [egress()],
          domains: [mapping()],
          environment_type: :production | :ephemeral | nil,
          kind: :application | :service,
          calls: [call()],
          callers: [String.t()],
          events: boolean()
        }

  @typedoc "The installation's settings (`Ehos.Operator.Environment`)."
  @type settings :: Environment.t()

  @environment_pattern ~r/\A[a-z0-9]([-a-z0-9]{0,52}[a-z0-9])?\z/
  @serve_pattern ~r/\A[a-z](-?[a-z0-9])*\z/
  @path_pattern ~r/\A\/[!-~]{0,255}\z/
  @profile_pattern ~r/\A[a-z0-9_]{1,63}\z/
  @uuid_pattern ~r/\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/

  # D-55: a release built by `mix phx.gen.release` runs as `nobody`, and Pod Security `restricted`
  # needs its number.
  @user 65_534
  @component "app.kubernetes.io/component"
  @ca_dir "/etc/ehos/ca"
  # D-68: the client key, mounted for the serving container alone.
  @sign_in_dir "/etc/ehos/sign-in"
  @sign_in_file "client.jwk"
  # The members of the private key file (D-68), and of its public half, which lacks "d".
  @private_members ~w(alg crv d kid kty use x)
  @data_ca_dir "/etc/ehos/data-ca"
  # D-143: the least memory a workload may ask for, as `ehos.yaml/v7` holds it: 16Mi; and the
  # forms the definition holds CPU and memory to.
  @memory_floor EhosDeployment.memory_floor()
  @compute_patterns Map.new(
                      EhosDeployment.compute_patterns(),
                      fn {key, pattern} -> {key, Regex.compile!(pattern)} end
                    )

  # #576: what the migration and the seed are given as `SECRET_KEY_BASE`, the same everywhere and
  # no key: the configuration `phx.new` writes raises at boot without one, and they seal nothing.
  @no_key_base "not-a-key-ehos-gives-migrations-and-seeds-no-session-key-see-eh-os-issue-576"

  # D-221: the variable that marks the seed run, `true` in the seed's container alone. Every other
  # container of the workload is given it as `false`, so an `ENV` left in the image cannot mark a
  # serving process or a migration as the seed run.
  @seed_run "EHOS_SEED_RUN"
  @init_tmp "init-tmp"

  @doc """
  The workload an `EhosDeployment`, as the API server returned it, asks for: `{:ok, workload}`,
  or `{:error, reason, message}` when its spec is not one the operator makes objects from. The
  definition checks all of it too; the operator does not rely on that (D-55).
  """
  @spec from_deployment(map()) :: {:ok, t()} | {:error, String.t(), String.t()}
  def from_deployment(%{"spec" => spec} = deployment) when is_map(spec) do
    with {:ok, application, environment} <- spec_names(spec),
         {:ok, image} <- image(spec),
         {:ok, health} <- health(spec["health"]),
         {:ok, serves} <- serves(spec["serves"], application, health),
         {:ok, binding} <- data_binding(deployment),
         {:ok, migrate} <- migrate(spec["migrate"], binding),
         {:ok, seed} <- seed(spec["seed"], binding),
         {:ok, sign_in} <- sign_in(spec["signIn"], application, serves),
         {:ok, people} <- people(spec["people"]),
         {:ok, mail} <- mail(spec["mail"]),
         {:ok, compute} <- compute(spec["compute"]),
         {:ok, secrets} <- secrets(spec["secrets"], application, environment),
         {:ok, egress} <- egress(spec["egress"]),
         {:ok, domains} <- domains(spec["domains"], serves),
         {:ok, kind} <- kind(spec["kind"]),
         {:ok, calls} <- calls(spec["calls"], kind),
         {:ok, callers} <- callers(spec["callers"], kind, application),
         :ok <- proxied_apart(secrets, egress) do
      {:ok,
       %__MODULE__{
         application: application,
         environment: environment,
         image: image,
         serves: serves,
         health: health,
         migrate: migrate,
         binding: binding,
         sign_in: sign_in,
         people: people,
         mail: mail,
         compute: compute,
         seed: seed,
         secrets: secrets,
         egress: egress,
         domains: domains,
         kind: kind,
         calls: calls,
         callers: callers,
         events: events?(spec)
       }}
    end
  end

  def from_deployment(_deployment), do: invalid("The deployment has no spec.")

  # D-206: what it publishes and subscribes to are its bus proxy's (`Ehos.Operator.BusProxy`).
  defp events?(spec),
    do: Enum.any?(["publishes", "subscribes"], &match?([_ | _], spec[&1]))

  # D-135: a workload that reaches a host through its proxy is given the proxy in variables HTTP
  # clients read; a secret given under one of those names would be a second variable of that name,
  # which the API server refuses, or one that sends the client elsewhere. `ehos.yaml/v5` is frozen
  # and lets a secret have such a name, harmless while no host is named.
  @proxy_variables ~w(HTTPS_PROXY HTTP_PROXY NO_PROXY ALL_PROXY)

  # D-155 (#1250): each of a public entry, each entry and each domain once. That the domain is one
  # the installation allows, and the environment a production one, is `servable/2`'s, which
  # needs the settings and the environment's type.
  defp domains(nil, _serves), do: {:ok, []}

  defp domains(domains, serves) when is_list(domains) and length(domains) <= 16 do
    public = for serve <- serves, serve.public, do: serve.name
    mappings = Enum.map(domains, &mapping/1)

    cond do
      Enum.any?(mappings, &(&1 == :error)) ->
        invalid(
          "Each of the deployment's domains names an entry, a domain of at most 200 " <>
            "characters in lowercase A-labels, and whether it is switched and removing."
        )

      not Enum.all?(mappings, &(&1.entry in public)) ->
        invalid("Each of the deployment's domains is mapped to a public entry it serves.")

      not (unique?(mappings, & &1.entry) and unique?(mappings, & &1.name)) ->
        invalid("The deployment's domains name each entry and each domain once.")

      true ->
        {:ok, mappings}
    end
  end

  defp domains(_domains, _serves),
    do: invalid("The deployment's domains are a list of at most 16.")

  defp mapping(%{"entry" => entry, "name" => name} = mapping)
       when is_binary(entry) and is_binary(name) and byte_size(name) <= 200 do
    switched = Map.get(mapping, "switched", false)
    removing = Map.get(mapping, "removing", false)

    if name =~ @mapped_domain and is_boolean(switched) and is_boolean(removing),
      do: %{entry: entry, name: name, switched: switched, removing: removing},
      else: :error
  end

  defp mapping(_mapping), do: :error

  defp proxied_apart(_secrets, []), do: :ok

  defp proxied_apart(secrets, _egress) do
    case Enum.filter(secrets, &(variable(&1.name) in @proxy_variables)) do
      [] ->
        :ok

      [secret | _] ->
        invalid(
          "The secret #{secret.name} would be the variable #{variable(secret.name)}, which the " <>
            "workload's proxy is given in: rename it, or name no host outside the installation."
        )
    end
  end

  # D-135: at most 32 hosts, each a name with its port, each pair once.
  defp egress(nil), do: {:ok, []}

  defp egress(hosts) when is_list(hosts) and length(hosts) <= 32 do
    parsed = Enum.map(hosts, &egress_host/1)

    cond do
      :error in parsed ->
        invalid(
          "A host outside the installation the deployment names is not a name with its port."
        )

      not unique?(parsed, & &1) ->
        invalid("The deployment names a host outside the installation twice.")

      true ->
        {:ok, Enum.sort(parsed)}
    end
  end

  defp egress(_hosts),
    do: invalid("The deployment's hosts outside the installation are not a list of at most 32.")

  defp egress_host(%{"host" => name, "port" => port})
       when is_binary(name) and byte_size(name) <= 253 and is_integer(port) and port in 1..65_535,
       do: if(Regex.match?(@egress_host, name), do: {name, port}, else: :error)

  defp egress_host(_host), do: :error

  # D-99: at most 32, each name once and one a secret may have, each path the application's own
  # value of that name, in this environment or as a template's default: the operator reads no other.
  defp secrets(nil, _application, _environment), do: {:ok, []}

  defp secrets(secrets, application, environment)
       when is_list(secrets) and length(secrets) <= 32 do
    parsed = Enum.map(secrets, &declared(&1, application, environment))

    cond do
      :error in parsed ->
        invalid(
          "A secret of the deployment is not its application's own value of a name it may have."
        )

      not unique?(parsed, & &1.name) ->
        invalid("The deployment names a secret twice.")

      true ->
        {:ok, Enum.sort_by(parsed, & &1.name)}
    end
  end

  defp secrets(_secrets, _application, _environment),
    do: invalid("The deployment's secrets are not a list of at most 32.")

  defp declared(
         %{"name" => name, "path" => path, "version" => version} = secret,
         application,
         environment
       )
       when is_integer(version) and version > 0 do
    version_id = secret["versionId"]

    if SecretStore.name?(name) and SecretStore.own_path?(path, application, environment, name) and
         (is_nil(version_id) or matches?(version_id, @uuid_pattern)),
       do: %{name: name, path: path, version: version, version_id: version_id},
       else: :error
  end

  defp declared(_secret, _application, _environment), do: :error

  # D-175: an application's spec says no kind.
  defp kind(nil), do: {:ok, :application}
  defp kind("application"), do: {:ok, :application}
  defp kind("service"), do: {:ok, :service}
  defp kind(_other), do: invalid("The deployment's kind is neither application nor service.")

  # D-175: an application calls each utility service once, on an entry and a port it serves; only
  # a utility service has callers, each another application, once.
  defp calls(nil, _kind), do: {:ok, []}

  defp calls(calls, :application) when is_list(calls) and length(calls) <= 16 do
    parsed = Enum.map(calls, &call/1)

    if :error in parsed or not unique?(parsed, & &1.service),
      do: invalid("The deployment's calls are not each a utility service once, with its entry."),
      else: {:ok, Enum.sort_by(parsed, & &1.service)}
  end

  defp calls(_calls, _kind),
    do: invalid("The deployment's calls are not a list of at most 16, on an application.")

  defp call(%{"service" => service, "entry" => entry, "port" => port}) do
    if Ehos.Cluster.application_name?(service) and matches?(entry, @serve_pattern) and
         byte_size(entry) <= 15 and port?(port),
       do: %{service: service, entry: entry, port: port},
       else: :error
  end

  defp call(_call), do: :error

  defp callers(nil, _kind, _application), do: {:ok, []}

  defp callers(callers, :service, application)
       when is_list(callers) and length(callers) <= @max_callers do
    if Enum.all?(callers, &Ehos.Cluster.application_name?/1) and unique?(callers, & &1) and
         application not in callers,
       do: {:ok, Enum.sort(callers)},
       else: invalid("The deployment's callers are not other applications, each once.")
  end

  defp callers(_callers, _kind, _application),
    do:
      invalid(
        "The deployment's callers are not a list of at most #{@max_callers}, on a utility " <>
          "service."
      )

  # D-81: the one way to need the people.
  defp people(nil), do: {:ok, nil}
  defp people("read"), do: {:ok, :read}
  defp people(_other), do: invalid("The deployment's people is not read.")

  # D-140: the level it asks to send mail at; the operator needs no more of it than that it asks.
  defp mail(nil), do: {:ok, nil}
  defp mail(%{"level" => "internal"}), do: {:ok, :internal}
  defp mail(%{"level" => "external"}), do: {:ok, :external}
  defp mail(_other), do: invalid("The deployment's mail names no level, internal or external.")

  # D-143: the CPU and memory it asks for, in the forms the definition holds them to, CPU more than
  # nothing and memory at least 16Mi, as `ehos.yaml/v7` holds them; the operator checks them again,
  # so a value a pod would not take is refused here, with a condition, rather than left as a
  # rollout that never starts.
  defp compute(nil), do: {:ok, nil}

  defp compute(%{} = compute) when map_size(compute) in 1..2 do
    with :ok <- known_keys(compute),
         {:ok, cpu} <- amount(compute["cpu"], :cpu, &Quantity.millicores/1, 1),
         {:ok, memory} <- amount(compute["memory"], :memory, &Quantity.bytes/1, @memory_floor) do
      {:ok, %{cpu: cpu, memory: memory}}
    else
      _invalid -> invalid("The deployment's compute is not CPU and memory as quantities.")
    end
  end

  defp compute(_other),
    do: invalid("The deployment's compute is not CPU and memory as quantities.")

  defp known_keys(compute),
    do: if(Map.keys(compute) -- ["cpu", "memory"] == [], do: :ok, else: :error)

  defp amount(nil, _key, _parse, _least), do: {:ok, nil}

  defp amount(text, key, parse, least) when is_binary(text) and byte_size(text) <= 20 do
    with true <- Regex.match?(Map.fetch!(@compute_patterns, key), text),
         {:ok, amount} when amount >= least <- parse.(text) do
      {:ok, text}
    else
      _other -> :error
    end
  end

  defp amount(_text, _key, _parse, _least), do: :error

  defp spec_names(%{"application" => application, "environment" => environment}) do
    if Ehos.Cluster.application_name?(application) and matches?(environment, @environment_pattern),
      do: {:ok, application, environment},
      else: invalid("The deployment's application or environment is not a name EHOS gives.")
  end

  defp spec_names(_spec), do: invalid("The deployment names no application or environment.")

  defp image(%{"image" => image}) do
    if Ehos.Cluster.pinned?(image),
      do: {:ok, image},
      else: invalid("The deployment's image is not pinned by digest.")
  end

  defp image(_spec), do: invalid("The deployment names no image.")

  defp health(%{"port" => port, "ready" => ready, "live" => live}) do
    if port?(port) and matches?(ready, @path_pattern) and matches?(live, @path_pattern),
      do: {:ok, %{port: port, ready: ready, live: live}},
      else: invalid("The deployment's health is not a port and two paths.")
  end

  defp health(_health), do: invalid("The deployment says nowhere to probe it.")

  defp serves(nil, _application, _health), do: {:ok, []}

  defp serves(serves, application, health) when is_list(serves) and length(serves) <= 16 do
    parsed = Enum.map(serves, &serve/1)

    cond do
      Enum.any?(parsed, &(&1 == :error)) ->
        invalid("An entry of the deployment's serves is not a name, a port and whether public.")

      not unique?(parsed, & &1.name) or not unique?(parsed, & &1.port) ->
        invalid("Two entries of the deployment's serves share a name or a port.")

      Enum.any?(parsed, &(&1.port == health.port)) ->
        invalid("An entry of the deployment's serves uses the health port.")

      Enum.any?(parsed, &(String.length(name(application, &1)) > 63)) ->
        invalid(
          "An entry's name, <application>-<entry>, is longer than 63 characters, so no " <>
            "Service, Ingress or host label can carry it."
        )

      true ->
        {:ok, parsed}
    end
  end

  defp serves(_serves, _application, _health),
    do: invalid("The deployment's serves is not a list of at most 16 entries.")

  defp serve(%{"name" => name, "port" => port, "public" => public}) do
    if matches?(name, @serve_pattern) and String.length(name) <= 15 and port?(port) and
         is_boolean(public),
       do: %{name: name, port: port, public: public},
       else: :error
  end

  defp serve(_serve), do: :error

  defp data_binding(deployment) do
    case Binding.from_deployment(deployment) do
      {:ok, binding} -> {:ok, binding}
      :none -> {:ok, nil}
      {:error, message} -> {:error, "InvalidBinding", message}
    end
  end

  # D-69: present only when the manifest declares sign_in, which needs a public web (D-68).
  defp sign_in(nil, _application, _serves), do: {:ok, nil}

  defp sign_in(%{"applications" => applications} = sign_in, application, serves)
       when map_size(sign_in) == 1 and is_list(applications) and length(applications) <= 16 do
    cond do
      not Enum.all?(applications, &Ehos.Cluster.application_name?/1) or
          not unique?(applications, & &1) ->
        invalid("The deployment's signIn names something other than distinct applications.")

      application in applications ->
        invalid("The deployment's signIn names its own application, not only others.")

      not public_web?(serves) ->
        invalid(
          "The deployment signs people in without a public entry web, where sign-in returns."
        )

      true ->
        {:ok, %{applications: applications}}
    end
  end

  defp sign_in(%{"applications" => _applications} = sign_in, _application, _serves)
       when map_size(sign_in) == 1,
       do: invalid("The deployment's signIn names more than 16 applications, or not as a list.")

  defp sign_in(_sign_in, _application, _serves),
    do: invalid("The deployment's signIn is not an object holding only applications.")

  # D-68: sign-in returns to the host of the entry web, so it must be exposed.
  defp public_web?(serves), do: Enum.any?(serves, &(&1.name == "web" and &1.public))

  defp migrate(nil, _binding), do: {:ok, []}

  defp migrate(command, nil) when is_list(command),
    do: invalid("The deployment migrates a schema it is not bound to.")

  defp migrate(command, _binding), do: command(command, "migrate")

  defp seed(nil, _binding), do: {:ok, nil}

  defp seed(seed, nil) when is_map(seed),
    do: invalid("The deployment seeds a schema it is not bound to.")

  defp seed(%{"command" => command} = seed, _binding) do
    profile = Map.get(seed, "profile")

    if is_nil(profile) or (is_binary(profile) and profile =~ @profile_pattern) do
      with {:ok, command} <- command(command, "seed"),
           do: {:ok, %{command: command, profile: profile}}
    else
      invalid("The deployment's seed profile is not a word.")
    end
  end

  defp seed(_seed, _binding), do: invalid("The deployment's seed has no command.")

  defp command(command, what)
       when is_list(command) and command != [] and length(command) <= 32 do
    if Enum.all?(command, &(is_binary(&1) and &1 != "" and String.length(&1) <= 1024)),
      do: {:ok, command},
      else: invalid("The deployment's #{what} command is not a list of arguments.")
  end

  defp command(_command, what),
    do: invalid("The deployment's #{what} command is not a list of arguments.")

  defp invalid(message), do: {:error, "InvalidSpec", message}

  defp matches?(value, pattern), do: is_binary(value) and value =~ pattern
  defp port?(port), do: is_integer(port) and port in 1024..65_535
  defp unique?(items, key), do: items |> Enum.uniq_by(key) |> length() == length(items)

  @doc """
  The name of an entry's `Service`, and of its `Ingress` and host label when it is public:
  `<application>` for `web`, `<application>-<entry>` for any other (D-55).

      iex> Ehos.Operator.Workload.name("ledger", %{name: "web"})
      "ledger"
      iex> Ehos.Operator.Workload.name("ledger", %{name: "api"})
      "ledger-api"
  """
  @spec name(String.t(), %{name: String.t()}) :: String.t()
  def name(application, %{name: entry}), do: Ehos.Cluster.entry_name(application, entry)

  @doc """
  An entry's address: `<name>.<environment>.<domain>` (D-55).

      iex> Ehos.Operator.Workload.host("ledger", "production", %{name: "api"}, "ehos.localhost")
      "ledger-api.production.ehos.localhost"
  """
  @spec host(String.t(), String.t(), %{name: String.t()}, String.t()) :: String.t()
  def host(application, environment, serve, domain),
    do: "#{name(application, serve)}.#{environment}.#{domain}"

  @doc """
  The one address that names `application` in `environment`, which pages send as `resource`
  (D-68): `https://<application>.<environment>.<domain>`, with no path and no trailing slash. It
  is the host its entry `web` would have, whether or not it serves `web`, because it names the
  application, not an endpoint; another of its entries' hosts never names it. The governance
  plane's side of the same string is `Ehos.Deployments.web_address/2`.

      iex> Ehos.Operator.Workload.application_address("tax", "production", "ehos.localhost")
      "https://tax.production.ehos.localhost"
  """
  @spec application_address(String.t(), String.t(), String.t()) :: String.t()
  def application_address(application, environment, domain),
    do: "https://" <> host(application, environment, %{name: "web"}, domain)

  @typedoc "An application in an environment, which names what is made for it there."
  @type names :: %{
          required(:application) => String.t(),
          required(:environment) => String.t(),
          optional(atom()) => term()
        }

  @doc """
  The application and environment an `EhosDeployment` names, when they are names the operator
  writes, whatever else its spec holds: what removing it needs, since a deployment written before
  a field was required may not be one `from_deployment/1` accepts.
  """
  @spec names(map()) :: {:ok, %{application: String.t(), environment: String.t()}} | :error
  def names(%{"spec" => spec}) when is_map(spec) do
    case spec_names(spec) do
      {:ok, application, environment} ->
        {:ok, %{application: application, environment: environment}}

      {:error, _reason, _message} ->
        :error
    end
  end

  def names(_deployment), do: :error

  @doc "The environment's namespace (D-55)."
  @spec namespace(names()) :: String.t()
  def namespace(%{environment: environment}), do: Environment.namespace_name(environment)

  @doc "The labels every object made for the workload carries, by which they are found again."
  @spec labels(names()) :: %{String.t() => String.t()}
  def labels(workload), do: Binding.labels(workload)

  @doc """
  The labels every object the operator makes in the environment carries, whichever application
  it is for: how it finds a name another application holds there.
  """
  @spec environment_labels(names()) :: %{String.t() => String.t()}
  def environment_labels(workload),
    do: Map.delete(labels(workload), Binding.application_label())

  @doc """
  The Secret an entry's certificate is kept in (D-62). Its prefix is its own, so no application's
  name makes it another object's: as `<name>-tls`, app `ehos-secret-key-base-foo`'s would be app
  `foo-tls`'s `SECRET_KEY_BASE`.
  """
  @spec tls_secret_name(String.t()) :: String.t()
  def tls_secret_name(name), do: "ehos-tls-" <> name

  @doc """
  The labels of the workload's pods, which its `Service`s and network rule select: the
  application's, and the component, so a binding's grants Job, which carries the application's
  label too, is never among them.
  """
  @spec selector(names()) :: %{String.t() => String.t()}
  def selector(%{application: application}),
    do: %{Binding.application_label() => application, @component => "workload"}

  @doc """
  The name of the Secret holding the workload's secrets (D-99), or nil when it is given none:
  `ehos-secrets-<application>-<hash>`, the hash of each name, path, version and EHOS's id of the
  version, so a deployment that resolves another version, or a value set again after a deletion
  that OpenBao numbers the same, names another Secret, and the one it replaces is left for the
  pods still running until the rollout is done.
  """
  @spec secrets_name(t()) :: String.t() | nil
  def secrets_name(%__MODULE__{secrets: []}), do: nil

  def secrets_name(%__MODULE__{application: application, secrets: secrets}) do
    references =
      Enum.map_join(secrets, "\n", &"#{&1.name} #{&1.path} #{&1.version} #{&1.version_id}")

    hash = :sha256 |> :crypto.hash(references) |> Base.encode16(case: :lower)
    "ehos-secrets-#{application}-#{binary_part(hash, 0, 16)}"
  end

  @doc "The labels by which the operator finds a workload's secrets' Secrets again."
  @spec secrets_selector(names()) :: %{String.t() => String.t()}
  def secrets_selector(%{application: application}) do
    {managed_by, operator} = Environment.managed_by()
    %{managed_by => operator, Binding.application_label() => application, @component => "secrets"}
  end

  @doc """
  The Secret holding the workload's secrets (D-99), with `values`, each secret's value by its
  name: the variable it is given, the name in upper case, holds it. Immutable: another version is
  another Secret (`secrets_name/1`).
  """
  @spec secrets(t(), %{String.t() => String.t()}) :: map()
  def secrets(%__MODULE__{} = workload, values) do
    metadata = metadata(secrets_name(workload), workload)

    %{
      "apiVersion" => "v1",
      "kind" => "Secret",
      "type" => "Opaque",
      "immutable" => true,
      "metadata" => Map.update!(metadata, "labels", &Map.merge(&1, secrets_selector(workload))),
      "stringData" => Map.new(workload.secrets, &{variable(&1.name), Map.fetch!(values, &1.name)})
    }
  end

  @doc "The variable a secret named `name` is given as: its name in upper case (D-99)."
  @spec variable(String.t()) :: String.t()
  def variable(name), do: String.upcase(name)

  @doc "The name of the Secret holding the workload's `SECRET_KEY_BASE`."
  @spec secret_key_base_name(names()) :: String.t()
  def secret_key_base_name(%{application: application}),
    do: "ehos-secret-key-base-" <> application

  @doc """
  The Secret holding `SECRET_KEY_BASE` (D-56), made once and never read by anyone but the
  workload: 64 random bytes, URL-safe.
  """
  @spec secret_key_base(t()) :: map()
  def secret_key_base(%__MODULE__{} = workload) do
    key = 64 |> :crypto.strong_rand_bytes() |> Base.url_encode64(padding: false)

    %{
      "apiVersion" => "v1",
      "kind" => "Secret",
      "type" => "Opaque",
      "metadata" => metadata(secret_key_base_name(workload), workload),
      "stringData" => %{"secret_key_base" => key}
    }
  end

  @doc """
  Whether the workload is a client of sign-in (D-64): its spec has `signIn`, which the governance
  plane writes only for a manifest that declares `sign_in` (D-69).
  """
  @spec signs_in?(t()) :: boolean()
  def signs_in?(%__MODULE__{sign_in: sign_in}), do: sign_in != nil

  @doc """
  Whether the workload has a client key (D-68): it signs people in, or it reads the people or
  sends mail, which it does as itself with that key (D-81, D-140, D-69 extended).
  """
  @spec client?(t()) :: boolean()
  def client?(%__MODULE__{people: people, mail: mail} = workload),
    do: signs_in?(workload) or people == :read or mail != nil

  @doc "The workload's client identifier (D-64): `<application>/<environment>`."
  @spec client_id(names()) :: String.t()
  def client_id(%{application: application, environment: environment}),
    do: "#{application}/#{environment}"

  @doc "The name of the Secret holding the workload's client key (D-68)."
  @spec sign_in_key_name(names()) :: String.t()
  def sign_in_key_name(%{application: application}), do: "ehos-sign-in-key-" <> application

  @doc "The key of the Secret's data that holds the private JWK, and the file it is mounted as."
  @spec sign_in_key_file() :: String.t()
  def sign_in_key_file, do: @sign_in_file

  @doc """
  The Secret holding the workload's client key (D-64, D-68), made once and never read by anyone
  but the operator and the workload: a new Ed25519 key, as a private JWK with `use` `sig`, `alg`
  `Ed25519` and its RFC 7638 thumbprint as `kid`.
  """
  @spec sign_in_key(t()) :: map()
  def sign_in_key(%__MODULE__{} = workload) do
    key = JOSE.JWK.generate_key({:okp, :Ed25519})
    {_modules, private} = JOSE.JWK.to_map(key)

    jwk =
      Map.merge(private, %{
        "use" => "sig",
        "alg" => "Ed25519",
        "kid" => JOSE.JWK.thumbprint(key)
      })

    %{
      "apiVersion" => "v1",
      "kind" => "Secret",
      "type" => "Opaque",
      # Never changed in place: a new key means deleting this one, which the next pass replaces.
      "immutable" => true,
      "metadata" => metadata(sign_in_key_name(workload), workload),
      "stringData" => %{@sign_in_file => Jason.encode!(jwk)}
    }
  end

  @doc """
  The public half of the private JWK `json`, as the deployment's status reports it (D-68): the
  same members without `d`. Refused unless it is exactly D-68's key: `d` and `x` each 32 bytes in
  canonical base64url, `x` the public key of `d`, and `kid` its RFC 7638 thumbprint. So a Secret
  changed by hand into anything else is never reported as the client's key, and what is reported
  is what the CRD admits.
  """
  @spec public_key(String.t()) :: {:ok, map()} | :error
  def public_key(json) when is_binary(json) do
    with {:ok, %{"kty" => "OKP", "crv" => "Ed25519", "use" => "sig", "alg" => "Ed25519"} = jwk} <-
           Jason.decode(json),
         true <- jwk |> Map.keys() |> Enum.sort() == @private_members,
         {:ok, d} <- key_bytes(jwk["d"]),
         {:ok, x} <- key_bytes(jwk["x"]),
         {^x, _private} <- :crypto.generate_key(:eddsa, :ed25519, d),
         true <- jwk["kid"] == thumbprint(jwk["x"]) do
      {:ok, Map.delete(jwk, "d")}
    else
      _invalid -> :error
    end
  end

  # 32 bytes, written as base64url without padding exactly as they encode back.
  defp key_bytes(encoded) when is_binary(encoded) do
    case Base.url_decode64(encoded, padding: false) do
      {:ok, <<_::binary-size(32)>> = bytes} ->
        if Base.url_encode64(bytes, padding: false) == encoded, do: {:ok, bytes}, else: :error

      _invalid ->
        :error
    end
  end

  defp key_bytes(_encoded), do: :error

  # RFC 7638 for an OKP key: SHA-256 over its required members, in lexicographic order.
  defp thumbprint(x) do
    canonical = ~s({"crv":"Ed25519","kty":"OKP","x":"#{x}"})
    Base.url_encode64(:crypto.hash(:sha256, canonical), padding: false)
  end

  @doc "The name of the rule admitting the ingress controller to the public entries."
  @spec network_policy_name(names()) :: String.t()
  def network_policy_name(%{application: application}),
    do: "ehos-ingress-" <> application

  @doc """
  The `Deployment` (D-55, D-56). Its pods name the installation's pull credential when the
  installation has one (`Ehos.Operator.Environment.image_pull_secrets/1`).
  """
  @spec deployment(t(), settings()) :: map()
  def deployment(%__MODULE__{} = workload, settings) do
    pod_labels =
      workload
      |> labels()
      |> Map.merge(selector(workload))
      |> Map.merge(image_label(workload))
      |> Map.merge(kind_label(workload))

    %{
      "apiVersion" => "apps/v1",
      "kind" => "Deployment",
      "metadata" => metadata(workload.application, workload),
      "spec" => %{
        "replicas" => 1,
        "revisionHistoryLimit" => 3,
        "progressDeadlineSeconds" => 180,
        "strategy" => %{
          "type" => "RollingUpdate",
          "rollingUpdate" => %{"maxUnavailable" => 0, "maxSurge" => 1}
        },
        "selector" => %{"matchLabels" => selector(workload)},
        "template" => %{
          "metadata" => %{"labels" => pod_labels},
          "spec" => pod(workload, settings)
        }
      }
    }
  end

  defp pod(workload, settings) do
    %{
      "automountServiceAccountToken" => false,
      # D-56: the workload is given exactly its variables, not one per Service in its namespace.
      "enableServiceLinks" => false,
      "securityContext" => %{
        "runAsNonRoot" => true,
        "runAsUser" => @user,
        "runAsGroup" => @user,
        "fsGroup" => @user,
        "seccompProfile" => %{"type" => "RuntimeDefault"}
      },
      "initContainers" => migration(workload, settings) ++ seeding(workload, settings),
      "containers" => [serving(workload, settings)],
      "volumes" => volumes(workload, settings)
    }
    |> Map.merge(Environment.image_pull_secrets(settings))
    |> Map.merge(Environment.priority(settings, workload.environment_type))
  end

  defp migration(%__MODULE__{migrate: []}, _settings), do: []

  defp migration(workload, settings),
    do: [as_owner(workload, settings, "migrate", workload.migrate, [not_the_seed_run()])]

  # A container that runs `command` from the workload's image before it starts, as the schema's
  # owner: its migration, then its seed.
  defp as_owner(workload, settings, name, command, variables) do
    %{
      "name" => name,
      "image" => workload.image,
      "command" => command,
      "env" => env(workload, settings, :owner) ++ variables,
      "securityContext" => container_security(),
      "volumeMounts" => mounts(workload, settings, @init_tmp)
    }
    |> put_resources(workload.compute)
  end

  # D-98: after the migration, as the schema's owner, with the profile its template named. D-221:
  # this container alone is given the mark of the seed run, which the engine requires before the
  # seed actor acts; the name's `EHOS_` prefix keeps any declared secret from carrying it.
  defp seeding(%__MODULE__{seed: nil}, _settings), do: []

  defp seeding(%__MODULE__{seed: seed} = workload, settings) do
    profile = if seed.profile, do: [value("EHOS_SEED_PROFILE", seed.profile)], else: []
    mark = [value(@seed_run, "true")]
    [as_owner(workload, settings, "seed", seed.command, mark ++ profile)]
  end

  defp not_the_seed_run, do: value(@seed_run, "false")

  defp serving(workload, settings) do
    health = workload.health

    %{
      "name" => "app",
      "image" => workload.image,
      "env" => env(workload, settings, :app) ++ [not_the_seed_run()],
      "ports" =>
        for serve <- workload.serves do
          %{"name" => serve.name, "containerPort" => serve.port, "protocol" => "TCP"}
        end,
      "readinessProbe" => probe(health.ready, health.port, %{"periodSeconds" => 5}),
      "livenessProbe" => probe(health.live, health.port, %{"periodSeconds" => 10}),
      # A release may take a while to start: liveness waits for it, within the rollout's deadline.
      "startupProbe" =>
        probe(health.live, health.port, %{"periodSeconds" => 2, "failureThreshold" => 60}),
      "securityContext" => container_security(),
      "volumeMounts" => mounts(workload, settings, "tmp") ++ sign_in_mount(workload)
    }
    |> put_resources(workload.compute)
  end

  # D-143: CPU as a request with no limit, so a workload that needs more is slowed down, never
  # stopped; memory as both request and limit, so the quota counts its peak. Without compute, no
  # `resources`, and the environment's `LimitRange` gives its defaults. The migration and the seed
  # ask for what the serving container does, so the pod's request is the same whichever runs.
  defp put_resources(container, nil), do: container

  defp put_resources(container, %{cpu: cpu, memory: memory}) do
    compute =
      Map.reject(%{"cpu" => cpu, "memory" => memory}, fn {_key, value} -> is_nil(value) end)

    Map.put(container, "resources", Room.compute_resources(compute))
  end

  defp sign_in_mount(workload) do
    if client?(workload),
      do: [%{"name" => "sign-in-key", "mountPath" => @sign_in_dir, "readOnly" => true}],
      else: []
  end

  defp probe(path, port, timing) do
    Map.merge(
      %{"httpGet" => %{"path" => path, "port" => port}, "timeoutSeconds" => 2},
      timing
    )
  end

  defp container_security do
    %{
      "allowPrivilegeEscalation" => false,
      "readOnlyRootFilesystem" => true,
      "capabilities" => %{"drop" => ["ALL"]}
    }
  end

  # D-175 (#1599): on a utility service's pods, the label the environment's rules tell them by, so
  # they open no connection to its other pods; admission lets only the operator, and the
  # controllers that copy it to the pods, set it. An application's pods carry none, so a release
  # that adds it rolls no application's pods. On the pods only, not in the selector, which never
  # changes: a workload never changes its kind.
  defp kind_label(%__MODULE__{kind: :service}),
    do: %{Environment.kind_label() => Environment.service_kind()}

  defp kind_label(%__MODULE__{kind: :application}), do: %{}

  # D-93, #454: on a workload's pods, the image they run, by the first 32 hex digits of its digest,
  # which a label holds; the log collector attributes every line and span to it. It changes only
  # with the image, which rolls the pods anyway, so a deployment of the same image starts no
  # rollout (D-65). On the pods only, not in the selector.
  defp image_label(%__MODULE__{image: image}) do
    case Ehos.Cluster.image_label(image) do
      nil -> %{}
      prefix -> %{"ehos.empowered.house/image" => prefix}
    end
  end

  @doc """
  The variables a container of the workload is given (D-56): `role` is `:app` for the serving
  container and `:owner` for the migration and the seed, whose `DATABASE_URL` and `POOL_SIZE` are
  the owner's (D-120). Only the serving container is given the session key and the declared
  secrets (#576): a script that writes its environment out, or a dependency of it that does, would
  put them in the logs. The rest is not secret, and an application's configuration may read it at
  boot.
  """
  @spec env(t(), settings(), Binding.role()) :: [map()]
  def env(%__MODULE__{} = workload, settings, role) do
    [
      value("EHOS_APPLICATION", workload.application),
      value("EHOS_ENVIRONMENT", workload.environment),
      value("EHOS_ISSUER", settings.issuer),
      value("EHOS_AUDIENCE", "#{workload.application}/#{workload.environment}")
    ] ++
      if(settings.ehos_ca, do: [value("EHOS_CA_FILE", @ca_dir <> "/ca.crt")], else: []) ++
      phx_host(workload, settings) ++
      server(role) ++
      [key_base(workload, role)] ++
      database(workload, settings, role) ++
      sign_in_limits(settings) ++
      client(workload, settings, role) ++
      telemetry(settings) ++
      proxied(workload, settings) ++
      bus(workload, settings) ++
      service_addresses(workload, role) ++ given_secrets(workload, role)
  end

  # D-175: each utility service a service agreement lets the serving container call, at its entry's
  # Service in the environment's namespace. Its pod's template changes with the list, so the pods
  # that start after a service agreement is given have the address, and those after it is withdrawn
  # do not.
  defp service_addresses(%__MODULE__{calls: calls} = workload, :app) do
    for call <- calls do
      value(service_variable(call.service), service_address(call, namespace(workload)))
    end
  end

  defp service_addresses(_workload, _role), do: []

  @doc "The variable a workload is given a utility service's address in, as `Ehos.Cluster` names it."
  @spec service_variable(String.t()) :: String.t()
  defdelegate service_variable(service), to: Ehos.Cluster

  @doc """
  A utility service's address in its environment (D-175): its entry's `Service`, by the name the
  cluster's DNS gives it in `namespace`, over HTTP, on `Ehos.Cluster.entry_port/0`. The entry's own
  port is not in it, so a caller's pods do not change when the service moves the entry (#1693).

      iex> Ehos.Operator.Workload.service_address(
      ...>   %{service: "invoice-pdf", entry: "http", port: 9090},
      ...>   "ehos-env-production"
      ...> )
      "http://invoice-pdf-http.ehos-env-production.svc:8080"
  """
  @spec service_address(call(), String.t()) :: String.t()
  def service_address(%{service: service, entry: entry}, namespace),
    do:
      "http://#{Ehos.Cluster.entry_name(service, entry)}.#{namespace}.svc:" <>
        "#{Ehos.Cluster.entry_port()}"

  # D-135: the workload's proxy, as `host:port` for a client EHOS's template configures, and in the
  # variables most HTTP clients read, in both cases; EHOS's own address, the cluster's names and
  # the pod's own stay off it, so EHOS's keys and the applications' calls do not go to the proxy,
  # which would refuse them. A client that reads none of these still meets the environment's
  # refusal of every connection out.
  defp proxied(%__MODULE__{egress: []}, _settings), do: []

  defp proxied(workload, settings) do
    address = proxy_address(workload)
    url = "http://" <> address

    direct =
      Enum.join(
        [
          "localhost",
          "127.0.0.1",
          "::1",
          ".svc",
          ".cluster.local",
          settings.domain,
          "." <> settings.domain
        ],
        ","
      )

    [
      value("EHOS_EGRESS_PROXY", address),
      value("HTTPS_PROXY", url),
      value("https_proxy", url),
      value("NO_PROXY", direct),
      value("no_proxy", direct)
    ]
  end

  # D-206, D-56: a workload that publishes or subscribes is given its bus proxy's address, where
  # the installation runs events.
  defp bus(%__MODULE__{events: true} = workload, %{events: %{}}),
    do: [value("EHOS_BUS_URL", BusProxy.url(workload))]

  defp bus(_workload, _settings), do: []

  # D-56: what a release made by `mix phx.gen.release` needs to start its endpoint, which only the
  # serving container does (#576).
  defp server(:app), do: [value("PHX_SERVER", "true")]
  defp server(_role), do: []

  defp key_base(workload, :app),
    do: secret("SECRET_KEY_BASE", secret_key_base_name(workload), "secret_key_base")

  defp key_base(_workload, _role), do: value("SECRET_KEY_BASE", @no_key_base)

  # D-113: how long a sign-in to an application lasts, in seconds, so the application's own session
  # ends when EHOS's does. Given to every container, as D-56's variables are, whatever it serves.
  defp sign_in_limits(%{sign_in_limits: %{absolute: absolute, idle: idle}}),
    do: [
      value("EHOS_SIGN_IN_ABSOLUTE", Integer.to_string(absolute)),
      value("EHOS_SIGN_IN_IDLE", Integer.to_string(idle))
    ]

  # D-99: each secret the workload declares, as its name in upper case, from its Secret, to the
  # serving container alone (#576). A declared `pool_size` is so the serving container's choice
  # alone, and the owner's containers keep the pool their role's limit gives (D-120).
  defp given_secrets(%__MODULE__{secrets: []}, _role), do: []
  defp given_secrets(_workload, role) when role != :app, do: []

  defp given_secrets(workload, :app) do
    name = secrets_name(workload)
    for secret <- workload.secrets, do: secret(variable(secret.name), name, variable(secret.name))
  end

  # D-93: where a workload sends its logs, and its traces when the installation sends them on, over
  # OTLP/HTTP, the one protocol the collector speaks; what nothing receives an SDK does not export,
  # metrics among them, rather than fail at each attempt (#454).
  defp telemetry(%{telemetry: %{"endpoint" => endpoint} = collector}) do
    [
      value("OTEL_EXPORTER_OTLP_ENDPOINT", endpoint),
      value("OTEL_EXPORTER_OTLP_PROTOCOL", "http/protobuf"),
      value("OTEL_METRICS_EXPORTER", "none")
    ] ++ if(collector["traces"] == true, do: [], else: [value("OTEL_TRACES_EXPORTER", "none")])
  end

  defp telemetry(_settings), do: []

  # D-64, D-68: the serving container is the client; the migration is not. The other
  # applications' addresses are for pages that sign people in, so a workload that only reads the
  # people (D-81) is given its identity and key alone.
  defp client(workload, settings, :app) do
    if client?(workload),
      do:
        identity(workload) ++
          if(signs_in?(workload),
            do: [value("EHOS_SIGN_IN_APPLICATIONS", sign_in_applications(workload, settings))],
            else: []
          ),
      else: []
  end

  defp client(_workload, _settings, _role), do: []

  defp identity(workload),
    do: [
      value("EHOS_CLIENT_ID", client_id(workload)),
      value("EHOS_CLIENT_KEY_FILE", @sign_in_dir <> "/" <> @sign_in_file)
    ]

  # D-68: each application its pages call, by name, to its application_address/3. Every declared
  # one has an address, agreed or not: an address is not a grant. Sorted by name, so a list written
  # in another order is the same value; it changes, and the pod's template with it, when the list
  # does or the installation's domain does.
  defp sign_in_applications(
         %__MODULE__{sign_in: %{applications: applications}} = workload,
         settings
       ) do
    applications
    |> Enum.sort()
    |> Enum.map(&{&1, application_address(&1, workload.environment, settings.domain)})
    |> Jason.OrderedObject.new()
    |> Jason.encode!()
  end

  # D-56: the host of its public address, the entry `Ehos.Cluster.host_entry/1` names.
  defp phx_host(workload, settings) do
    public = Enum.filter(workload.serves, & &1.public)
    entry = public |> Enum.map(& &1.name) |> Ehos.Cluster.host_entry()

    case Enum.find(public, &(&1.name == entry)) do
      nil ->
        []

      serve ->
        [value("PHX_HOST", served_host(workload, serve, settings))]
    end
  end

  # D-155 (#1250): the domain once the governance plane marked its mapping switched, which it does
  # only once sign-in returns there; the canonical host otherwise, and again once it clears the mark.
  defp served_host(workload, serve, settings) do
    case Enum.find(workload.domains, &(&1.entry == serve.name and &1.switched)) do
      nil -> host(workload.application, workload.environment, serve, settings.domain)
      mapping -> mapping.name
    end
  end

  defp database(%__MODULE__{binding: nil}, _settings, _role), do: []

  # D-240: DATABASE_CHANNEL_BINDING, require on an instance, the entry's value outside.
  defp database(%__MODULE__{binding: binding} = workload, settings, role) do
    channel_binding = Binding.location(binding, settings).channel_binding

    [
      secret("DATABASE_URL", Binding.secret_name(binding, role), "uri"),
      value("DATABASE_SCHEMA", binding.schema),
      value("DATABASE_CA_CERT_FILE", @data_ca_dir <> "/ca.crt"),
      value("DATABASE_CHANNEL_BINDING", Ehos.ChannelBinding.to_variable(channel_binding))
    ] ++ pool_size(workload, settings, role)
  end

  # D-120: a pool that fits the role's limit. The serving container's: two copies during a rollout
  # (`maxSurge: 1`), each with two connections beside its pool, such as Oban's notifier. The
  # owner's, for the migration and the seed, which run one at a time in a pod: one copy, with two
  # beside it; a migration on `Ecto.Migrator.with_repo` keeps the pool that sets. A workload that
  # declares a secret `pool_size` chose its serving container's pool, which is then that secret.
  defp pool_size(%__MODULE__{secrets: secrets}, settings, :app) do
    if Enum.any?(secrets, &(variable(&1.name) == "POOL_SIZE")),
      do: [],
      else: [value("POOL_SIZE", Integer.to_string(pool(settings, :app)))]
  end

  defp pool_size(_workload, settings, :owner),
    do: [value("POOL_SIZE", Integer.to_string(pool(settings, :owner)))]

  @doc """
  The `POOL_SIZE` a container of the workload is given for `role` (D-120): half the runtime role's
  connection limit less two for the serving container, the owner's limit less two for the
  migration and the seed, at least 1.

      iex> Ehos.Operator.Workload.pool(%{runtime_connection_limit: 20, owner_connection_limit: 5}, :app)
      8
      iex> Ehos.Operator.Workload.pool(%{runtime_connection_limit: 20, owner_connection_limit: 5}, :owner)
      3
  """
  @spec pool(
          %{
            required(:runtime_connection_limit) => pos_integer(),
            required(:owner_connection_limit) => pos_integer(),
            optional(atom()) => term()
          },
          Binding.role()
        ) :: pos_integer()
  def pool(%{runtime_connection_limit: limit}, :app) when is_integer(limit),
    do: max(1, div(limit, 2) - 2)

  def pool(%{owner_connection_limit: limit}, :owner) when is_integer(limit),
    do: max(1, limit - 2)

  defp value(name, value), do: %{"name" => name, "value" => value}

  defp secret(name, secret, key),
    do: %{"name" => name, "valueFrom" => %{"secretKeyRef" => %{"name" => secret, "key" => key}}}

  # #576: the migration and the seed write to a /tmp of their own, so nothing they leave there is
  # read by the serving container, which holds the secrets, and nothing it leaves is read by them
  # when the pod's sandbox starts again.
  defp mounts(workload, settings, scratch) do
    [%{"name" => scratch, "mountPath" => "/tmp"}] ++
      if(settings.ehos_ca,
        do: [%{"name" => "ehos-ca", "mountPath" => @ca_dir, "readOnly" => true}],
        else: []
      ) ++
      if(workload.binding,
        do: [%{"name" => "data-ca", "mountPath" => @data_ca_dir, "readOnly" => true}],
        else: []
      )
  end

  # The CAs' certificates are the ConfigMaps trust-manager copies into every environment (D-59):
  # for a database outside the installation, its own CA's alone (D-170).
  defp volumes(workload, settings) do
    [Environment.tmp_volume(settings)] ++
      if(workload.migrate != [] or workload.seed != nil,
        do: [Environment.tmp_volume(settings, @init_tmp)],
        else: []
      ) ++
      if(settings.ehos_ca,
        do: [%{"name" => "ehos-ca", "configMap" => %{"name" => "ehos-ca"}}],
        else: []
      ) ++
      if(workload.binding,
        do: [
          %{
            "name" => "data-ca",
            "configMap" => %{"name" => Binding.location(workload.binding, settings).ca}
          }
        ],
        else: []
      ) ++ sign_in_volume(workload)
  end

  # Readable by the workload's group alone (fsGroup), and only the private JWK.
  defp sign_in_volume(workload) do
    if client?(workload),
      do: [
        %{
          "name" => "sign-in-key",
          "secret" => %{
            "secretName" => sign_in_key_name(workload),
            "defaultMode" => 0o440,
            "items" => [%{"key" => @sign_in_file, "path" => @sign_in_file}]
          }
        }
      ],
      else: []
  end

  @doc """
  A `Service` per entry: the stable address inside the installation (D-55). It answers on
  `Ehos.Cluster.entry_port/0`, which a caller's address and the public route name, whatever port
  the entry's pods serve, and on the entry's own port too, which an address given before
  `entry_port/0` names (#1693).
  """
  @spec services(t()) :: [map()]
  def services(%__MODULE__{} = workload) do
    for serve <- workload.serves do
      %{
        "apiVersion" => "v1",
        "kind" => "Service",
        "metadata" => metadata(name(workload.application, serve), workload),
        "spec" => %{
          "type" => "ClusterIP",
          "selector" => selector(workload),
          "ports" => service_ports(serve)
        }
      }
    end
  end

  # Each to the entry's container port by its name, so a pod that serves the entry on another
  # port is reached by the same Service port. The second port's name starts with a digit, which
  # no entry's name does, so the two never meet.
  defp service_ports(serve) do
    stable = %{
      "name" => serve.name,
      "port" => Ehos.Cluster.entry_port(),
      "targetPort" => serve.name,
      "protocol" => "TCP"
    }

    if serve.port == Ehos.Cluster.entry_port(),
      do: [stable],
      else: [stable, %{stable | "name" => "0-own", "port" => serve.port}]
  end

  @doc "The namespace every environment's addresses are in (D-117), as `Ehos.Cluster` names it."
  @spec addresses_namespace() :: String.t()
  defdelegate addresses_namespace, to: Ehos.Cluster

  @doc "The namespace every application's egress proxy is in (D-135)."
  @spec egress_namespace() :: String.t()
  def egress_namespace, do: @egress

  @doc "The port an egress proxy listens on."
  @spec proxy_port() :: pos_integer()
  def proxy_port, do: @proxy_port

  @doc """
  The name of the application's egress proxy in its environment, in `ehos-egress`, which every
  environment's proxies share: one an application and environment name together, digested, so no
  two pairs share it and it stays a Service's name, at most 63 characters.
  """
  @spec proxy_name(names()) :: String.t()
  def proxy_name(%{application: application, environment: environment}) do
    digest =
      :crypto.hash(:sha256, environment <> "/" <> application)
      |> Base.encode16(case: :lower)
      |> binary_part(0, 20)

    "ehos-proxy-" <> digest
  end

  @doc """
  The labels of the application's egress proxy's pods in its environment, which its rule and the
  rule of the workload's that names it select, and by which D-135's admission recognises it.
  """
  @spec proxy_selector(names()) :: %{String.t() => String.t()}
  def proxy_selector(%{application: application, environment: environment}) do
    %{
      @component => "egress-proxy",
      Binding.application_label() => application,
      Environment.environment_label() => environment
    }
  end

  @doc "The proxy's address as the workload is given it, `host:port`."
  @spec proxy_address(names()) :: String.t()
  def proxy_address(names),
    do: "#{proxy_name(names)}.#{@egress}.svc.cluster.local:#{@proxy_port}"

  @doc "The name of the rule admitting the workload to its egress proxy."
  @spec egress_policy_name(names()) :: String.t()
  def egress_policy_name(%{application: application}), do: "ehos-egress-" <> application

  @doc """
  The rule that admits the workload's pods to their egress proxy, and nothing else beside what the
  environment's own rules admit, or nil when it names no host outside the installation (D-135).
  """
  @spec egress_policy(t()) :: map() | nil
  def egress_policy(%__MODULE__{egress: []}), do: nil

  def egress_policy(%__MODULE__{} = workload) do
    %{
      "apiVersion" => "networking.k8s.io/v1",
      "kind" => "NetworkPolicy",
      "metadata" => metadata(egress_policy_name(workload), workload),
      "spec" => %{
        "podSelector" => %{"matchLabels" => selector(workload)},
        "policyTypes" => ["Egress"],
        "egress" => [
          %{
            "to" => [
              %{
                "namespaceSelector" => %{
                  "matchLabels" => %{"kubernetes.io/metadata.name" => @egress}
                },
                "podSelector" => %{"matchLabels" => proxy_selector(workload)}
              }
            ],
            "ports" => [%{"port" => @proxy_port, "protocol" => "TCP"}]
          }
        ]
      }
    }
  end

  @doc "The label an address carries with its host's first label."
  @spec host_label() :: String.t()
  def host_label, do: @host_label

  @doc "The label an address carries with the uid of its environment's namespace."
  @spec namespace_uid_label() :: String.t()
  def namespace_uid_label, do: @namespace_uid

  @doc """
  The name of an address in `ehos-addresses`: from the uid of its environment's namespace and its
  host's first label, so an environment made again under an old name names its addresses afresh,
  and two entries with the same host share one: the controller refuses the second by its Service,
  whose name is that host label, and the chart's policy by the address's labels, which never change.

      iex> Ehos.Operator.Workload.address_name("6c1f0e3a-0000-4000-8000-000000000000", "ledger")
      "ehos-address-6ae0b18ec02f42393f07"
  """
  @spec address_name(String.t(), String.t()) :: String.t()
  def address_name(namespace_uid, host_label) do
    digest = :crypto.hash(:sha256, namespace_uid <> "/" <> host_label)
    "ehos-address-" <> binary_part(Base.encode16(digest, case: :lower), 0, 20)
  end

  @doc """
  An address per public entry, in `ehos-addresses` (D-117, #828), as `{host label, Service,
  Ingress}`: an `ExternalName` Service naming the entry's own Service,
  `<entry's Service>.ehos-env-<environment>.svc.cluster.local`, and an `Ingress` to it of the same
  name, with one host (D-55). The Ingress carries the installation's annotations, its class as
  Traefik's `kubernetes.io/ingress.class` annotation, which a Traefik that reads no IngressClass
  still reads, and, when the installation asks for one, a certificate for that host in
  `ehos-tls-<its name>` (D-62), which cert-manager issues there with the Ingress's labels.
  """
  @spec addresses(t(), settings(), String.t()) :: [{String.t(), map(), map()}]
  def addresses(%__MODULE__{} = workload, settings, namespace_uid) do
    %{"tls" => tls?} = settings.ingress
    annotations = address_annotations(settings)

    for serve <- workload.serves, serve.public do
      host_label = name(workload.application, serve)
      name = address_name(namespace_uid, host_label)
      host = host(workload.application, workload.environment, serve, settings.domain)

      metadata = %{
        "name" => name,
        "namespace" => addresses_namespace(),
        "labels" =>
          workload
          |> labels()
          |> Map.merge(%{@host_label => host_label, @namespace_uid => namespace_uid})
      }

      service = %{
        "apiVersion" => "v1",
        "kind" => "Service",
        "metadata" => metadata,
        "spec" => %{
          "type" => "ExternalName",
          "externalName" => "#{host_label}.#{namespace(workload)}.svc.cluster.local",
          "ports" => [
            %{"name" => serve.name, "port" => Ehos.Cluster.entry_port(), "protocol" => "TCP"}
          ]
        }
      }

      spec =
        %{
          "rules" => [
            %{
              "host" => host,
              "http" => %{
                "paths" => [
                  %{
                    "path" => "/",
                    "pathType" => "Prefix",
                    "backend" => %{
                      "service" => %{"name" => name, "port" => %{"name" => serve.name}}
                    }
                  }
                ]
              }
            }
          ]
        }
        |> then(
          &if(tls?,
            do: Map.put(&1, "tls", [%{"hosts" => [host], "secretName" => tls_secret_name(name)}]),
            else: &1
          )
        )

      ingress = %{
        "apiVersion" => "networking.k8s.io/v1",
        "kind" => "Ingress",
        "metadata" =>
          if(annotations == %{},
            do: metadata,
            else: Map.put(metadata, "annotations", annotations)
          ),
        "spec" => spec
      }

      {host_label, service, ingress}
    end
  end

  @doc "The label a mapping's `Ingress` carries, `\"true\"` (D-155)."
  @spec mapped_label() :: String.t()
  def mapped_label, do: @mapped

  @doc """
  The workload with the mapped domains it may serve (D-155), and `:ok`, or the refusal of those it
  left out as `{:error, reason, message}`: every mapping in an environment that is not a
  production one, and a mapping of a domain that is not under one the installation allows, or is
  its own host or under it. One left out is served as if it were not mapped, its entry at its
  canonical address, so a domain taken out of the allowed list stops nothing else the deployment
  asks for. The operator's admission policy refuses such a route too; this says why first.
  """
  @spec servable(t(), settings()) :: {t(), :ok | {:error, String.t(), String.t()}}
  def servable(%__MODULE__{domains: []} = workload, _settings), do: {workload, :ok}

  def servable(%__MODULE__{environment_type: type} = workload, _settings)
      when type != :production,
      do:
        {%{workload | domains: []},
         {:error, "DomainNotProduction",
          "A domain is mapped only to an entry in a production environment."}}

  def servable(%__MODULE__{domains: domains} = workload, settings) do
    case Enum.split_with(domains, &allowed?(&1.name, settings)) do
      {_allowed, []} ->
        {workload, :ok}

      {allowed, [refused | _rest]} ->
        {%{workload | domains: allowed},
         {:error, "DomainNotAllowed",
          "#{refused.name} is not under a domain the installation allows " <>
            "(environments.domains.allowed), or is #{settings.domain} or under it."}}
    end
  end

  defp allowed?(name, settings) do
    not under?(name, settings.domain) and
      Enum.any?(settings.allowed_domains, &under?(name, &1))
  end

  defp under?(name, domain), do: name == domain or String.ends_with?(name, "." <> domain)

  @doc """
  The entries whose canonical address is withdrawn for its mapped domain (D-155, *Active*): a
  mapping the governance plane marked switched and is not removing, once the spec that marks it is
  available, `status.lastAvailable`, so the workload runs at the domain, and an earlier pass
  reported the domain's certificate issued, so the domain serves before the canonical address goes.
  A withdrawal the status already reports for that domain holds while a later spec, which keeps the
  mark, rolls out: the canonical address coming back would ask for its certificate again on every
  deployment. Otherwise the canonical address serves beside the domain.
  """
  @spec withdrawn_entries(t(), map()) :: [String.t()]
  def withdrawn_entries(%__MODULE__{domains: domains}, resource) do
    available? = get_in(resource, ["status", "lastAvailable"]) == resource["spec"]
    reported = get_in(resource, ["status", "domains"]) || []

    for mapping <- domains,
        mapping.switched and not mapping.removing,
        withdrawn?(reported, mapping, available?),
        do: mapping.entry
  end

  defp withdrawn?(reported, %{entry: entry, name: name}, available?) do
    Enum.any?(reported, fn report ->
      report["entry"] == entry and report["name"] == name and
        (report["canonical"] == "Withdrawn" or
           (available? and get_in(report, ["certificate", "ready"]) == "True"))
    end)
  end

  @doc """
  The `Ingress` of each mapped domain, in `ehos-addresses`, as `{mapping, Ingress}` (D-155): named
  after the domain, so Kubernetes refuses a second route for it, with that one host, to the entry's
  address, the `ExternalName` Service `addresses/3` makes, and TLS from `ehos-tls-<domain>`, which
  cert-manager issues from the annotations every address carries, the ACME account's under public
  certificates, which a mapping needs. It carries the address's labels and `mapped_label/0`.
  """
  @spec mapped_ingresses(t(), settings(), String.t()) :: [{mapping(), map()}]
  def mapped_ingresses(%__MODULE__{} = workload, settings, namespace_uid) do
    annotations = address_annotations(settings)

    for mapping <- workload.domains,
        serve = Enum.find(workload.serves, &(&1.name == mapping.entry and &1.public)) do
      host_label = name(workload.application, serve)

      metadata =
        %{
          "name" => mapping.name,
          "namespace" => addresses_namespace(),
          "labels" =>
            workload
            |> labels()
            |> Map.merge(%{
              @host_label => host_label,
              @namespace_uid => namespace_uid,
              @mapped => "true"
            })
        }
        |> then(&if(annotations == %{}, do: &1, else: Map.put(&1, "annotations", annotations)))

      ingress = %{
        "apiVersion" => "networking.k8s.io/v1",
        "kind" => "Ingress",
        "metadata" => metadata,
        "spec" => %{
          "rules" => [
            %{
              "host" => mapping.name,
              "http" => %{
                "paths" => [
                  %{
                    "path" => "/",
                    "pathType" => "Prefix",
                    "backend" => %{
                      "service" => %{
                        "name" => address_name(namespace_uid, host_label),
                        "port" => %{"name" => serve.name}
                      }
                    }
                  }
                ]
              }
            }
          ],
          "tls" => [%{"hosts" => [mapping.name], "secretName" => tls_secret_name(mapping.name)}]
        }
      }

      {mapping, ingress}
    end
  end

  # The installation's annotations, and its class as Traefik's annotation (D-117).
  defp address_annotations(%{ingress: %{"className" => class, "annotations" => annotations}}) do
    if class == "",
      do: annotations,
      else: Map.put(annotations, "kubernetes.io/ingress.class", class)
  end

  @doc """
  The rule that admits the ingress controller's pods to the public entries' ports, or nil when
  none is public: an environment denies all ingress otherwise (D-55).
  """
  @spec network_policy(t(), settings()) :: map() | nil
  def network_policy(%__MODULE__{} = workload, settings) do
    # By the entry's name, as `callers_policy/1` admits, for the same rollout.
    case for(serve <- workload.serves, serve.public, do: serve.name) do
      [] ->
        nil

      names ->
        %{"namespace" => namespace, "podLabels" => pod_labels} = settings.ingress_controller

        %{
          "apiVersion" => "networking.k8s.io/v1",
          "kind" => "NetworkPolicy",
          "metadata" => metadata(network_policy_name(workload), workload),
          "spec" => %{
            "podSelector" => %{"matchLabels" => selector(workload)},
            "policyTypes" => ["Ingress"],
            "ingress" => [
              %{
                "from" => [
                  %{
                    "namespaceSelector" => %{
                      "matchLabels" => %{"kubernetes.io/metadata.name" => namespace}
                    },
                    "podSelector" => %{"matchLabels" => pod_labels}
                  }
                ],
                "ports" => for(name <- names, do: %{"port" => name, "protocol" => "TCP"})
              }
            ]
          }
        }
    end
  end

  @doc "The name of the rule admitting a utility service's callers (D-175)."
  @spec callers_policy_name(names()) :: String.t()
  def callers_policy_name(%{application: application}), do: "ehos-callers-" <> application

  @doc """
  The rule that admits, on each port a utility service serves, the workload pods of each
  application whose service agreement holds there, and no other pod (D-175), or nil for an
  application, a service with no callers or one that serves nothing. It names no namespace, so
  only pods of the service's own environment match, by the application's label and the workload's,
  which admission lets only the operator and the controllers that copy them set (D-136).
  """
  @spec callers_policy(t()) :: map() | nil
  def callers_policy(%__MODULE__{kind: :service, callers: [_ | _], serves: [_ | _]} = workload) do
    %{
      "apiVersion" => "networking.k8s.io/v1",
      "kind" => "NetworkPolicy",
      "metadata" => metadata(callers_policy_name(workload), workload),
      "spec" => %{
        "podSelector" => %{"matchLabels" => selector(workload)},
        "policyTypes" => ["Ingress"],
        "ingress" => [
          %{
            "from" => [
              %{
                "podSelector" => %{
                  "matchLabels" => %{@component => "workload"},
                  "matchExpressions" => [
                    %{
                      "key" => Binding.application_label(),
                      "operator" => "In",
                      "values" => workload.callers
                    }
                  ]
                }
              }
            ],
            # By the entry's name, which each pod resolves as its `Service`'s `targetPort` does, so
            # callers reach the old pods and the new while a rollout moves an entry's port (#1613).
            "ports" =>
              for(serve <- workload.serves, do: %{"port" => serve.name, "protocol" => "TCP"})
          }
        ]
      }
    }
  end

  def callers_policy(%__MODULE__{}), do: nil

  defp metadata(name, workload),
    do: %{"name" => name, "namespace" => namespace(workload), "labels" => labels(workload)}
end
