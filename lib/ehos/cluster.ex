defmodule Ehos.Cluster do
  @moduledoc """
  EHOS's objects in the Kubernetes API: the contract between the governance plane, which writes
  them, and the operator, which realises them (D-23, D-28).

  Five kinds, all namespaced in `ehos-system`, in the group `ehos.empowered.house`:

    * `EhosEnvironment` — a separate instance of the platform (`Ehos.Cluster.V1Alpha1.EhosEnvironment`)
    * `EhosApplication` — a workload EHOS knows about (`Ehos.Cluster.V1Alpha1.EhosApplication`)
    * `EhosDeployment` — one application's image, by digest, in one environment
      (`Ehos.Cluster.V1Alpha1.EhosDeployment`)
    * `EhosSession` — a person's database session on one application in one environment, from
      which the operator makes the session's role (`Ehos.Cluster.V1Alpha1.EhosSession`, D-171)
    * `EhosResource` — a PostgreSQL database outside the installation, which the chart writes and
      the operator checks (`Ehos.Cluster.V1Alpha1.EhosResource`, D-170)

  The governance plane writes `spec`, but the chart writes an `EhosResource`'s; the operator
  writes `status`. The YAML the distribution
  installs is generated from these definitions by `mix ehos.gen.crds`.
  """

  use Boundary,
    top_level?: true,
    deps: [],
    exports: [
      Quantity,
      Quota,
      Client,
      Room,
      SecretStore,
      V1Alpha1.EhosApplication,
      V1Alpha1.EhosDeployment,
      V1Alpha1.EhosEnvironment,
      V1Alpha1.EhosResource,
      V1Alpha1.EhosSession
    ]

  alias Bonny.API.CRD
  alias Ehos.Cluster.V1Alpha1

  @group "ehos.empowered.house"

  # D-28: an image by digest, in OCI's reference grammar and in ASCII alone, as every validator of
  # it reads it the same way: Elixir's, RE2 in the API server and PostgreSQL's. A registry, an
  # optional port, a repository path, then the digest.
  @image_by_digest "^[a-z0-9]([a-z0-9.-]*[a-z0-9])?(:[0-9]{1,5})?" <>
                     "(/[a-z0-9]([a-z0-9._-]*[a-z0-9])?)+@sha256:[a-f0-9]{64}$"
  @max_image_length 255

  # D-38, D-48: an application's name is a DNS label that starts with a letter: its shape, at most
  # 63 characters long. It reaches object names, API paths, host names and SQL, so the governance
  # plane and the operator check it alike.
  @application_name "^[a-z]([-a-z0-9]{0,61}[a-z0-9])?$"
  @application_name_shape "[a-z]([-a-z0-9]*[a-z0-9])?"
  @max_application_name 63
  @application_name_shape_regex Regex.compile!("\\A" <> @application_name_shape <> "\\z")

  # Anchored at the text's very ends: PCRE's `$` also matches before a final newline, which
  # PostgreSQL's and RE2's do not.
  @image_regex Regex.compile!(
                 "\\A" <>
                   (@image_by_digest |> String.trim_leading("^") |> String.trim_trailing("$")) <>
                   "\\z"
               )

  # Anchored as the image's is, for the same reason.
  @application_name_regex Regex.compile!(
                            "\\A" <>
                              (@application_name
                               |> String.trim_leading("^")
                               |> String.trim_trailing("$")) <> "\\z"
                          )

  # D-171: a session's role, `ehos_s_` and 20 characters, matched whole everywhere, so it never
  # overlaps a binding's roles or groups, which end `_owner`, `_app`, `_read` or `_write`.
  @session_role "^ehos_s_[a-z0-9]{20}$"
  @session_role_regex ~r/\Aehos_s_[a-z0-9]{20}\z/

  # D-171: a SCRAM-SHA-256 verifier and nothing else, in the form CloudNativePG forwards unchanged:
  # 4096 to 100 000 iterations, a salt of 12 to 88 characters and two 32-byte keys, each in
  # standard padded base64. The client computes the iterations; the bound keeps a value sane.
  @base64_block "[A-Za-z0-9+/]"
  @scram_key "#{@base64_block}{42}[AEIMQUYcgkosw048]="
  @scram_verifier "^SCRAM-SHA-256\\$(409[6-9]|4[1-9][0-9]{2}|[5-9][0-9]{3}|[1-9][0-9]{4}|100000):" <>
                    "(#{@base64_block}{4}){2,21}" <>
                    "(#{@base64_block}{2}==|#{@base64_block}{3}=|#{@base64_block}{4})" <>
                    "\\$#{@scram_key}:#{@scram_key}$"
  @scram_verifier_regex Regex.compile!(
                          "\\A" <>
                            (@scram_verifier
                             |> String.trim_leading("^")
                             |> String.trim_trailing("$")) <> "\\z"
                        )

  @doc """
  The pattern a session's role's name matches (D-171): `ehos_s_` and 20 characters of
  `[a-z0-9]`, whole, as every engine EHOS uses reads it.
  """
  @spec session_role() :: String.t()
  def session_role, do: @session_role

  @doc """
  Whether `name` is a session's role's name, as `session_role/0` says.

      iex> Ehos.Cluster.session_role?("ehos_s_k3v9q0w2m7d1x8c4b6na")
      true
      iex> Ehos.Cluster.session_role?("ehos_s_ledger_production_read")
      false
  """
  @spec session_role?(term()) :: boolean()
  def session_role?(name), do: is_binary(name) and Regex.match?(@session_role_regex, name)

  @doc """
  The pattern a session's password verifier matches (D-171): `SCRAM-SHA-256$<iterations>:<salt>$<StoredKey>:<ServerKey>`,
  with nothing before or after, as every engine EHOS uses reads it.
  """
  @spec scram_verifier() :: String.t()
  def scram_verifier, do: @scram_verifier

  @doc """
  Whether `value` is, whole, a SCRAM-SHA-256 verifier as `scram_verifier/0` says: the one copy of
  the rule the kind's schema, the operator and the governance plane check.

      iex> key = String.duplicate("A", 43) <> "="
      iex> Ehos.Cluster.scram_verifier?("SCRAM-SHA-256$4096:c2FsdHNhbHRzYWx0$" <> key <> ":" <> key)
      true
      iex> Ehos.Cluster.scram_verifier?("SCRAM-SHA-256$4096:c2FsdHNhbHRzYWx0$" <> key <> ":" <> key <> "\\n")
      false
  """
  @spec scram_verifier?(term()) :: boolean()
  def scram_verifier?(value), do: is_binary(value) and Regex.match?(@scram_verifier_regex, value)

  @doc """
  The pattern an image by digest matches, as a regular expression every engine EHOS uses reads
  alike: `<registry>[:<port>]/<repository>@sha256:<64 hexadecimal digits>`, lowercase ASCII.
  """
  @spec image_by_digest() :: String.t()
  def image_by_digest, do: @image_by_digest

  @doc """
  The most applications that may call one utility service in one environment (D-175): what an
  `EhosDeployment`'s `callers` holds, and so how many service agreements hold there at once.
  """
  @spec max_callers() :: pos_integer()
  def max_callers, do: 128

  @doc "The longest image reference EHOS takes, which a `varchar(255)` holds."
  @spec max_image_length() :: pos_integer()
  def max_image_length, do: @max_image_length

  @doc """
  Whether `image` is pinned by digest, as `image_by_digest/0` says, and no longer than
  `max_image_length/0`.

      iex> Ehos.Cluster.pinned?("ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64))
      true
      iex> Ehos.Cluster.pinned?("ghcr.io/empoweredhouse/ledger:1")
      false
  """
  @spec pinned?(term()) :: boolean()
  def pinned?(image) do
    is_binary(image) and byte_size(image) <= @max_image_length and
      Regex.match?(@image_regex, image)
  end

  @doc """
  What a workload's pods say they run, from `image`, pinned by digest: the first 32 hex digits of
  its digest, the value of their `ehos.empowered.house/image` label, and of `ehos.image` on every
  line the log collector attributes to them (D-93's clarification, #454). The operator labels the
  pods with it and `Ehos.Telemetry` reads a deployment's lines by it, so both take it from here.

      iex> Ehos.Cluster.image_label("ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("ab", 32))
      "abababababababababababababababab"
      iex> Ehos.Cluster.image_label("ghcr.io/empoweredhouse/ledger:1")
      nil
  """
  @spec image_label(String.t()) :: String.t() | nil
  def image_label(image) when is_binary(image) do
    case Regex.run(~r/@sha256:([0-9a-f]{32})[0-9a-f]{32}\z/, image, capture: :all_but_first) do
      [prefix] when is_binary(prefix) -> prefix
      _none -> nil
    end
  end

  @doc """
  The pattern an application's name matches, as a regular expression every engine EHOS uses reads
  alike: a DNS label of at most 63 characters that starts with a letter. The `EhosDeployment`
  definition carries it; `application_name?/1` is the same rule in Elixir.
  """
  @spec application_name() :: String.t()
  def application_name, do: @application_name

  @doc """
  Whether `name` is one an application can have, as `application_name/0` says: the one copy of the
  rule the governance plane (`Ehos.Applications.name?/1`) and the operator both check, which
  cannot depend on each other (D-23).

      iex> Ehos.Cluster.application_name?("ledger-2")
      true
      iex> Ehos.Cluster.application_name?("Ledger")
      false
  """
  @spec application_name?(term()) :: boolean()
  def application_name?(name),
    do: is_binary(name) and Regex.match?(@application_name_regex, name)

  @doc "The longest an application's name may be, a DNS label's length."
  @spec max_application_name() :: pos_integer()
  def max_application_name, do: @max_application_name

  @doc """
  Whether `name` has the shape of an application's name, whatever its length: so a name refused
  by `application_name?/1` can be told to be too long, or badly formed.

      iex> Ehos.Cluster.application_name_shape?(String.duplicate("a", 64))
      true
      iex> Ehos.Cluster.application_name_shape?("ledger-")
      false
  """
  @spec application_name_shape?(term()) :: boolean()
  def application_name_shape?(name),
    do: is_binary(name) and Regex.match?(@application_name_shape_regex, name)

  @doc "The API group of every EHOS object."
  @spec group() :: String.t()
  def group, do: @group

  @doc """
  The label naming the application an object belongs to: on an `EhosDeployment`, which the
  governance plane writes, and on what the operator makes for it.
  """
  @spec application_label() :: String.t()
  def application_label, do: "ehos.empowered.house/application"

  @doc """
  The label naming the environment an object belongs to, by which an environment's namespace
  waits for its `EhosDeployment`s (D-100).
  """
  @spec environment_label() :: String.t()
  def environment_label, do: "ehos.empowered.house/environment"

  @doc """
  The label naming the schema an `EhosDeployment` binds, by which the operator drops a schema only
  when no other deployment names it (D-101).
  """
  @spec schema_label() :: String.t()
  def schema_label, do: "ehos.empowered.house/schema"

  @doc """
  The label naming the data resource an `EhosDeployment` binds, by which the operator finds the
  deployments whose place holds the check of a database outside the installation (D-196).
  """
  @spec resource_label() :: String.t()
  def resource_label, do: "ehos.empowered.house/resource"

  @doc "The namespace every EHOS object lives in (D-28)."
  @spec namespace() :: String.t()
  def namespace, do: "ehos-system"

  @doc """
  The namespace the operator realises the environment `name` in (D-55). An environment's name has
  at most 54 characters, so that this is a DNS label of at most 63.

      iex> Ehos.Cluster.environment_namespace("production")
      "ehos-env-production"
  """
  @spec environment_namespace(String.t()) :: String.t()
  def environment_namespace(name), do: "ehos-env-" <> name

  @doc """
  The namespace every environment's addresses are in, apart from what its applications hold
  (D-117, #828): the operator writes them there, and cert-manager keeps their certificates there,
  which the governance plane lists (D-162).
  """
  @spec addresses_namespace() :: String.t()
  def addresses_namespace, do: "ehos-addresses"

  @doc """
  The variable an application's workload is given a utility service's address in (D-175):
  `EHOS_SERVICE_<NAME>_URL`, the service's name in upper case with `-` as `_`. The operator gives
  it, and the console and the API show it.

      iex> Ehos.Cluster.service_variable("invoice-pdf")
      "EHOS_SERVICE_INVOICE_PDF_URL"
  """
  @spec service_variable(String.t()) :: String.t()
  def service_variable(service),
    do: "EHOS_SERVICE_" <> String.upcase(String.replace(service, "-", "_")) <> "_URL"

  @doc """
  The port of an entry's `Service`, the same for every entry, which a caller's address and the
  public route name (D-175): an entry that moves to another port in its pods keeps its address, so
  its callers are not started again and their pods reach it meanwhile.

      iex> Ehos.Cluster.entry_port()
      8080
  """
  @spec entry_port() :: 8080
  def entry_port, do: 8080

  @doc """
  What an application's entry is called in its environment, the name of its `Service` and, when it
  is public, of its `Ingress` and its host's first label (D-55): `<application>` for `web`,
  `<application>-<entry>` for any other. The governance plane refuses a deployment whose names
  another application's are there; the operator names its objects so.

      iex> Ehos.Cluster.entry_name("ledger", "web")
      "ledger"
      iex> Ehos.Cluster.entry_name("ledger", "api")
      "ledger-api"
  """
  @spec entry_name(String.t(), String.t()) :: String.t()
  def entry_name(application, "web"), do: application
  def entry_name(application, entry), do: "#{application}-#{entry}"

  @doc """
  The public entry whose host is `PHX_HOST`, among `entries`, a workload's public entries in the
  order it serves them (D-56): `web` when it is one, otherwise the first; `nil` for none. The
  operator sets `PHX_HOST` from it, and the governance plane maps sign-in to the same one (D-155).

      iex> Ehos.Cluster.host_entry(["api", "web"])
      "web"
      iex> Ehos.Cluster.host_entry(["api", "admin"])
      "api"
      iex> Ehos.Cluster.host_entry([])
      nil
  """
  @spec host_entry([String.t()]) :: String.t() | nil
  def host_entry(entries), do: if("web" in entries, do: "web", else: List.first(entries))

  @doc "The custom resource definitions for every EHOS kind, in a stable order."
  @spec crds() :: [CRD.t()]
  def crds do
    [
      crd("EhosEnvironment", ["ehosenv"], V1Alpha1.EhosEnvironment),
      crd("EhosApplication", ["ehosapp"], V1Alpha1.EhosApplication),
      crd("EhosDeployment", ["ehosdeploy"], V1Alpha1.EhosDeployment),
      crd("EhosSession", ["ehossession"], V1Alpha1.EhosSession),
      crd("EhosResource", ["ehosresource"], V1Alpha1.EhosResource)
    ]
  end

  @doc """
  The manifest of each custom resource definition, as the distribution installs it.

  Every definition is labelled as part of EHOS and kept by Helm when the chart is uninstalled:
  deleting a definition deletes every object of its kind (D-30).
  """
  @spec manifests() :: [map()]
  def manifests do
    for crd <- crds() do
      crd
      |> CRD.to_manifest()
      # `kubectl get ehos` lists every kind. Set here because bonny's CRD type has no categories.
      |> put_in([:spec, :names, :categories], ["ehos"])
      |> put_in([:metadata, :labels], %{"app.kubernetes.io/part-of" => "ehos"})
      |> put_in([:metadata, :annotations], %{"helm.sh/resource-policy" => "keep"})
    end
  end

  @typedoc """
  How a node reaches the Kubernetes API: the pod's own service account, in the cluster, or a
  kubeconfig file and one of its contexts, in development (`c:Ehos.Cluster.Client.connect/1`).
  """
  @type connection :: :service_account | {:kubeconfig, Path.t(), String.t()}

  @typedoc """
  Why a call failed: the API server's reason, `:timeout`, or `:not_a_list` for a list answered
  without its items (`items/1`).
  """
  @type error ::
          :not_found
          | :already_exists
          | :conflict
          | {:forbidden, String.t()}
          | {:invalid, String.t()}
          | :timeout
          | :not_a_list
          | :not_a_log
          | :too_many_pages
          | term()

  @doc """
  The items of a list `c:Ehos.Cluster.Client.read/3` answered. An empty list may come back as
  `"items": null`, which is no items; an answer with no `items` at all is not a list, and is
  `{:error, :not_a_list}` rather than read as an empty one.
  """
  @spec items({:ok, map()} | {:error, error()}) :: {:ok, [map()]} | {:error, error()}
  def items({:ok, %{"items" => items}}) when is_list(items), do: {:ok, items}
  def items({:ok, %{"items" => nil}}), do: {:ok, []}
  def items({:ok, _other}), do: {:error, :not_a_list}
  def items({:error, reason}), do: {:error, reason}

  @doc """
  Describes a failure `c:Ehos.Cluster.Client.read/3` or `c:Ehos.Cluster.Client.run/3` returned,
  for a log line or a condition's message.
  """
  @spec describe(error()) :: String.t()
  def describe({:forbidden, message}), do: message
  def describe({:invalid, message}), do: message
  def describe(:timeout), do: "the Kubernetes API did not answer in time"
  def describe(:not_a_list), do: "the Kubernetes API answered a list with no items"
  def describe(:not_a_log), do: "the Kubernetes API answered a pod's log with an object"

  def describe(:too_many_pages),
    do: "the Kubernetes API answered a list in more pages than EHOS reads"

  def describe(reason) when is_atom(reason), do: Atom.to_string(reason)
  # A middleware's error carries the request, whose headers hold the operator's token and whose
  # body may hold a password: only the error itself is said.
  def describe(%K8s.Middleware.Error{middleware: middleware, error: error}),
    do: "#{inspect(middleware)} failed: #{describe(error)}"

  # `k8s` runs Mint in active mode for the requests EHOS makes (only a websocket upgrade, which EHOS
  # does not use, reads passively), so Mint's own timeout is only that of opening the connection,
  # `Ehos.Cluster.ConnectTimeout`'s: nothing was sent. It stays apart from `:timeout`, a request
  # that may have reached the API server, which a caller confirms by reading back (#2088).
  def describe(%K8s.Client.HTTPError{
        adapter_specific_error: %Mint.TransportError{reason: :timeout}
      }),
      do: "the Kubernetes API did not accept a connection in time"

  def describe(%{__exception__: true} = exception), do: Exception.message(exception)
  def describe({:exit, reason}), do: "the Kubernetes client stopped: " <> exited(reason)
  # Any other struct may hold the connection or the request, so it is named, never inspected.
  def describe(%module{}), do: inspect(module)
  def describe(reason), do: inspect(reason)

  # A stack's frames may carry their arguments, the connection among them.
  defp exited({%{__exception__: true} = exception, _stack}), do: Exception.message(exception)
  defp exited(reason) when is_atom(reason), do: inspect(reason)
  defp exited(_reason), do: "for a reason not shown, since it may hold the request"

  defp crd(kind, short_names, version) do
    %CRD{
      group: @group,
      scope: :Namespaced,
      names: CRD.kind_to_names(kind, short_names),
      versions: [version]
    }
  end
end
