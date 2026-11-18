defmodule Ehos.FakeKubernetes do
  @moduledoc """
  A Kubernetes API server for tests of EHOS's own clients: it serves discovery for the kinds EHOS
  writes, and hands every other request to the test's handler, over real HTTPS, so the `k8s`
  library is exercised as it is against a cluster and nothing of it is mocked.

      %{kubeconfig: path} = Ehos.FakeKubernetes.start!(tmp_dir, fn conn -> ... end)

  The handler receives the `Plug.Conn`, with the body read into `conn.assigns.body` (decoded JSON,
  or `nil`), and answers with `respond/3`. Its certificate is self-signed, and the kubeconfig skips
  its verification: what is under test is what EHOS does with the answers.

  A module that starts one is `async: true, group: :kubernetes_api`, so one such module runs at a
  time. The `k8s` library opens each new connection in one process for the whole node, with two
  TLS handshakes, and each server makes its own keys: modules that start servers at once compete
  for that process and the CPU, and under `mix precommit`'s load a call passed its timeout.
  """

  @behaviour Plug

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  import Plug.Conn

  # What discovery reports: each group version, and the resources in it.
  @resources %{
    "v1" => [
      %{"name" => "namespaces", "kind" => "Namespace", "namespaced" => false},
      %{"name" => "nodes", "kind" => "Node", "namespaced" => false},
      %{"name" => "pods", "kind" => "Pod", "namespaced" => true},
      # D-170: a check Job's pod's log, which holds its result.
      %{"name" => "pods/log", "kind" => "Pod", "namespaced" => true},
      %{"name" => "resourcequotas", "kind" => "ResourceQuota", "namespaced" => true}
    ],
    # A review the API server keeps nowhere, as a real one lists it (D-149).
    "authentication.k8s.io/v1" => [
      %{"name" => "tokenreviews", "kind" => "TokenReview", "namespaced" => false}
    ],
    "rbac.authorization.k8s.io/v1" => [
      %{"name" => "rolebindings", "kind" => "RoleBinding", "namespaced" => true}
    ],
    "ehos.empowered.house/v1alpha1" => [
      %{"name" => "ehosenvironments", "kind" => "EhosEnvironment", "namespaced" => true},
      %{"name" => "ehosapplications", "kind" => "EhosApplication", "namespaced" => true},
      %{"name" => "ehosdeployments", "kind" => "EhosDeployment", "namespaced" => true},
      %{"name" => "ehossessions", "kind" => "EhosSession", "namespaced" => true},
      %{"name" => "ehosresources", "kind" => "EhosResource", "namespaced" => true}
    ],
    "postgresql.cnpg.io/v1" => [
      %{"name" => "databases", "kind" => "Database", "namespaced" => true}
    ],
    # metrics-server's (D-90), absent from a cluster without it: `start!/3`'s `:without`.
    "metrics.k8s.io/v1beta1" => [
      %{"name" => "nodes", "kind" => "NodeMetrics", "namespaced" => false},
      %{"name" => "pods", "kind" => "PodMetrics", "namespaced" => true}
    ]
  }

  @doc """
  Starts the server for the current test, stopped with it, and writes a kubeconfig for it into
  `dir` under the context `fake`. `handler` answers every request but discovery.

  `without:` names group versions discovery leaves out, as a cluster without metrics-server has
  no `metrics.k8s.io/v1beta1`.
  """
  @spec start!(Path.t(), (Plug.Conn.t() -> Plug.Conn.t()), keyword()) :: %{
          kubeconfig: Path.t(),
          port: pos_integer()
        }
  def start!(dir, handler, opts \\ []) do
    resources = Map.drop(@resources, Keyword.get(opts, :without, []))

    # RSA, which Bandit's default cipher suites take; the test data's default EC curve they do not.
    rsa = [key: {:rsa, 2048, 65_537}]

    %{server_config: tls} =
      :public_key.pkix_test_data(%{
        server_chain: %{root: rsa, intermediates: [], peer: rsa},
        client_chain: %{root: rsa, intermediates: [], peer: rsa}
      })

    server =
      ExUnit.Callbacks.start_supervised!(
        {Bandit,
         plug: {__MODULE__, {handler, resources}},
         scheme: :https,
         ip: {127, 0, 0, 1},
         port: 0,
         thousand_island_options: [transport_options: Keyword.take(tls, [:cert, :key, :cacerts])]}
      )

    {:ok, {_ip, port}} = ThousandIsland.listener_info(server)
    %{kubeconfig: kubeconfig!(dir, port), port: port}
  end

  @doc """
  Writes a kubeconfig into `dir` whose context `fake` reaches an API server on `port` of the
  loopback address over HTTPS, skipping its certificate's check, and returns its path.
  """
  @spec kubeconfig!(Path.t(), pos_integer()) :: Path.t()
  def kubeconfig!(dir, port) do
    path = Path.join(dir, "kubeconfig")

    File.write!(path, """
    apiVersion: v1
    kind: Config
    clusters:
      - name: fake
        cluster: {server: "https://127.0.0.1:#{port}", insecure-skip-tls-verify: true}
    users:
      - name: tester
        user: {token: fake-token}
    contexts:
      - name: fake
        context: {cluster: fake, user: tester}
    current-context: fake
    """)

    path
  end

  @doc "Answers `status` with `body` as JSON."
  @spec respond(Plug.Conn.t(), pos_integer(), term()) :: Plug.Conn.t()
  def respond(conn, status, body) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(body))
  end

  @doc "A Kubernetes `Status` refusing with `reason`, as the API server answers."
  @spec status(Plug.Conn.t(), pos_integer(), String.t(), String.t()) :: Plug.Conn.t()
  def status(conn, code, reason, message) do
    respond(conn, code, %{
      "kind" => "Status",
      "apiVersion" => "v1",
      "status" => "Failure",
      "reason" => reason,
      "message" => message,
      "code" => code
    })
  end

  @impl Plug
  def init(options), do: options

  @impl Plug
  def call(%Plug.Conn{method: "GET", request_path: "/api"} = conn, _options),
    do: respond(conn, 200, %{"kind" => "APIVersions", "versions" => ["v1"]})

  def call(%Plug.Conn{method: "GET", request_path: "/apis"} = conn, {_handler, resources}) do
    groups =
      for {group_version, _resources} <- resources, String.contains?(group_version, "/") do
        [group, version] = String.split(group_version, "/")

        %{
          "name" => group,
          "versions" => [%{"groupVersion" => group_version, "version" => version}],
          "preferredVersion" => %{"groupVersion" => group_version, "version" => version}
        }
      end

    respond(conn, 200, %{"kind" => "APIGroupList", "groups" => groups})
  end

  def call(%Plug.Conn{method: "GET", request_path: "/api/v1"} = conn, {_handler, resources}),
    do: discovery(conn, resources, "v1")

  def call(
        %Plug.Conn{method: "GET", path_info: ["apis", group, version]} = conn,
        {_handler, resources}
      ),
      do: discovery(conn, resources, group <> "/" <> version)

  def call(conn, {handler, _resources}) do
    {:ok, body, conn} = read_body(conn)
    handler.(assign(conn, :body, if(body == "", do: nil, else: Jason.decode!(body))))
  end

  defp discovery(conn, resources, group_version) do
    resources =
      for resource <- Map.get(resources, group_version, []) do
        Map.put(resource, "verbs", ~w(get list watch create update patch delete))
      end

    respond(conn, 200, %{
      "kind" => "APIResourceList",
      "groupVersion" => group_version,
      "resources" => resources
    })
  end
end
