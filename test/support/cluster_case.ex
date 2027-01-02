defmodule Ehos.ClusterCase do
  @moduledoc """
  Tests that run against the local cluster `mix ehos.cluster up` creates, with EHOS installed from
  its chart. They are tagged `:cluster`, excluded by default, and run with
  `mix test --only cluster --timeout 600000` (CI's `Cluster` job does so after
  `mix ehos.cluster up`); the run's timeout bounds a module's restore in `setup_all`.

  They talk to the cluster through `kubectl`, always naming its context, so they never touch
  another cluster. Authorization is tested with real requests made as a service account
  (`--as`) and `--dry-run=server`: the API server authorizes and validates them in full, and
  nothing is created.
  """

  use ExUnit.CaseTemplate
  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  alias Ehos.Dev.Cluster
  alias Ehos.Dev.ServerCheck
  alias Ehos.Operator.Environment
  alias Ehos.Operator.Workload

  # #2797: how often a wait for a deployment reads its application's pods, and the longest log
  # line it prints: Elixir's Logger cuts a line at 8 KiB.
  @pods_every 30
  @longest_line 8192

  # #2797: how many pods' text a wait keeps, the most recently read first.
  @pods_kept 4

  @typedoc "A pod a wait reads, by its namespace and `pod/<name>`."
  @type pod() :: {String.t(), String.t()}

  @typedoc "What a read of pods found: each pod's text, why the read failed, or no pod."
  @type pods_read() :: {:pods, [{pod(), String.t()}]} | {:unread, String.t()} | :none

  @typedoc "What a wait keeps of the pods it read: each pod's text, or why the only read failed."
  @type kept() :: [{pod() | :unread, String.t()}]

  # The chart's data namespace, where its PostgreSQL instances run.
  @data "ehos-data"
  # D-194: what tells a test's stand-in for the data relay from the relay's own pods.
  @relay_stand_in "ehos.empowered.house/relay-stand-in"

  # D-183: a module carries exactly one tier tag. `:cluster` is the core a pull request waits for;
  # the others run in CI's full run, and an `--only cluster` run would include a module that also
  # carried `:cluster`, since ExUnit's include wins over its exclude.
  @tiers [:cluster, :cluster_load, :cluster_failover, :cluster_full]

  using opts do
    tier = Keyword.get(opts, :tier, :cluster)

    if tier not in @tiers do
      raise ArgumentError, "tier: must be one of #{inspect(@tiers)}, got: #{inspect(tier)}"
    end

    quote do
      import Ehos.ClusterCase

      @moduletag unquote(tier)
    end
  end

  @doc "The tier tags of D-183 a module that uses this case may carry, the core's first."
  @spec tiers() :: [atom()]
  def tiers, do: @tiers

  @doc "The cluster the tests run against, as `Ehos.Dev.Cluster.cluster/1` describes it."
  @spec cluster() :: Cluster.t()
  def cluster, do: Cluster.cluster()

  @doc "The namespace EHOS is installed in."
  @spec namespace() :: String.t()
  def namespace, do: Ehos.Cluster.namespace()

  @doc "The resource name of every EHOS kind, as RBAC rules name it."
  @spec ehos_resources() :: [String.t()]
  def ehos_resources, do: for(crd <- Ehos.Cluster.manifests(), do: crd.spec.names.plural)

  @doc "The Kubernetes user a service account of the EHOS release acts as."
  @spec service_account(String.t()) :: String.t()
  def service_account(component), do: "system:serviceaccount:#{namespace()}:ehos-#{component}"

  @doc """
  Runs `kubectl` against the cluster with `args`, returning its combined output and exit status.
  """
  @spec kubectl([String.t()]) :: {String.t(), non_neg_integer()}
  def kubectl(args) do
    System.cmd("kubectl", ["--context", Cluster.context(cluster()) | args],
      stderr_to_stdout: true
    )
  end

  @doc "Runs `kubectl` and returns its output, failing the test when it fails."
  @spec kubectl!([String.t()]) :: String.t()
  def kubectl!(args) do
    case kubectl(args) do
      {output, 0} ->
        output

      {output, status} ->
        ExUnit.Assertions.flunk(
          redacted("kubectl #{Enum.join(args, " ")} exited #{status}:\n#{output}")
        )
    end
  end

  @doc """
  Runs `kubectl` against the cluster with `args`, returning its stdout and its stderr apart, and its
  exit status.

  A command run with `kubectl exec` writes its stderr through kubectl's, and `kubectl/1` merges the
  two in whatever order they arrive: an error can land after the answer (#930, #959). Read what a
  command prints in a pod with this, or with `kubectl_stdout!/1`.
  """
  @spec kubectl_stdout([String.t()]) :: {String.t(), String.t(), non_neg_integer()}
  def kubectl_stdout(args), do: captured(args, ~s(exec kubectl "$@" 2>"$0"), [])

  @doc """
  Runs `kubectl` as `kubectl_stdout/1` does, with `input` on its stdin: for a secret that a command
  in a pod reads (`kubectl exec -i`), which kubectl's arguments would show to any process on this
  machine. The shell takes it from its environment, which only this user reads, and unsets it
  there before kubectl starts, so kubectl's environment does not hold it; its own printf writes
  it, and no file holds it.
  """
  @spec kubectl_stdout([String.t()], binary()) :: {String.t(), String.t(), non_neg_integer()}
  def kubectl_stdout(args, input),
    do:
      captured(
        args,
        ~s(i=$KUBECTL_INPUT; unset KUBECTL_INPUT; printf '%s' "$i" | kubectl "$@" 2>"$0"),
        [
          {"KUBECTL_INPUT", input}
        ]
      )

  defp captured(args, script, env) do
    # Random, not System.unique_integer/1: parallel test runs share the directory.
    name = "kubectl-stderr-" <> Base.url_encode64(:crypto.strong_rand_bytes(12), padding: false)
    stderr = Path.join(System.tmp_dir!(), name)

    # System.cmd/3 captures stdout alone or both merged, so the shell sends stderr to a file. The
    # file is the script's $0 and kubectl's arguments are its $@, so none is read as shell.
    try do
      {stdout, status} =
        System.cmd(
          "sh",
          ["-c", script, stderr, "--context", Cluster.context(cluster()) | args],
          env: env
        )

      {stdout, File.read!(stderr), status}
    after
      File.rm(stderr)
    end
  end

  @doc """
  Runs `kubectl` and returns its stdout alone, failing the test with its stderr too when it fails.
  """
  @spec kubectl_stdout!([String.t()]) :: String.t()
  def kubectl_stdout!(args) do
    case kubectl_stdout(args) do
      {stdout, _stderr, 0} -> stdout
      failure -> failed!(args, failure, 1)
    end
  end

  # `attempt` is said when it is not the first: the attempts before it failed on the Kubernetes
  # API's timeout, and what they printed is not shown. A script run in the operator's container
  # can hold a NATS seed, and a crash prints its arguments, so the message is `redacted/1` (#2228).
  @spec failed!([String.t()], {String.t(), String.t(), non_neg_integer()}, pos_integer()) ::
          no_return()
  defp failed!(args, {stdout, stderr, status}, attempt) do
    tried =
      if attempt > 1, do: " on attempt #{attempt}, after the API timed out", else: ""

    ExUnit.Assertions.flunk(
      redacted(
        "kubectl #{Enum.join(args, " ")} exited #{status}#{tried}:\n#{stdout}\nstderr:\n#{stderr}"
      )
    )
  end

  @doc """
  The line of a script for the governance container's `bin/ehos eval` that waits, for up to a
  minute and a half, until the database answers over `repo`, as `bin/migrate` waits. It belongs
  first in the function given to `Ecto.Migrator.with_repo/2`: that starts a new pool, whose first
  query is refused when no connection opens within about 4 seconds, as happens on a busy node
  (#2715).
  """
  @spec database_awaited() :: String.t()
  def database_awaited do
    ~s|:ok = Ehos.Release.await(fn -> Ehos.HealthImpl.check("SELECT 1", 1_000, repo) end, 30, 2_000)|
  end

  @doc """
  Runs `script` in the operator's container with `bin/ehos eval`, as the operator, and returns its
  stdout; fails the test with its stderr too when it fails.

  Each call to the Kubernetes API first asks the API for its resources, since `k8s` keeps no
  discovery cache, and a new BEAM also opens a new connection, so a busy API server can take longer
  than the client's 10 s, or than the 2 s it gives a new connection. The operator then tries again
  on its next pass (#2058); this runs the script again after 5 s, up to 3 times in all, when it
  failed with `Ehos.Cluster.describe/1`'s sentence for either timeout (#2088). A script run here
  says those sentences only for a call to the Kubernetes API, and calls the API only before it
  changes anything, so running it again repeats nothing.
  """
  @spec operator_eval!(String.t()) :: String.t()
  def operator_eval!(script) do
    case operator_eval(script, 1) do
      {:ok, stdout} -> stdout
      {:error, {args, failure, attempt}} -> failed!(args, failure, attempt)
    end
  end

  defp operator_eval(script, attempt) do
    args =
      ["--namespace", namespace(), "exec", "deploy/ehos-operator", "--container", "operator"] ++
        ["--", "/app/bin/ehos", "eval", script]

    case kubectl_stdout(args) do
      {stdout, _stderr, 0} -> {:ok, stdout}
      failure -> evaluated_again(script, attempt, args, failure)
    end
  end

  @eval_attempts 3

  # The request's timeout, and the connection's: `k8s` answers Mint's error for the second.
  @api_timeouts [
    Ehos.Cluster.describe(:timeout),
    Ehos.Cluster.describe(%K8s.Client.HTTPError{
      message: "timeout",
      adapter_specific_error: %Mint.TransportError{reason: :timeout}
    })
  ]

  # kubectl's own words when its exec stream to the API server times out (#2227).
  @exec_lost ["i/o timeout", "error reading from error stream"]

  @doc """
  Runs `script` as `operator_eval!/1` does, for a read inside `await/3`: answers `{:ok, stdout}`,
  or `:slow` when the last attempt failed because the Kubernetes API, or kubectl's connection to
  it, was slow, which a wait should outlast. Any other failure fails the test as
  `operator_eval!/1` does, so it says why.
  """
  @spec operator_read(String.t()) :: {:ok, String.t()} | :slow
  def operator_read(script) do
    case operator_eval(script, 1) do
      {:ok, stdout} ->
        {:ok, stdout}

      {:error, {args, {_stdout, stderr, _status} = failure, attempt}} ->
        if String.contains?(stderr, @api_timeouts ++ @exec_lost),
          do: :slow,
          else: failed!(args, failure, attempt)
    end
  end

  defp evaluated_again(script, attempt, args, {_stdout, stderr, _status} = failure)
       when attempt < @eval_attempts do
    if String.contains?(stderr, @api_timeouts) do
      Process.sleep(5_000)
      operator_eval(script, attempt + 1)
    else
      {:error, {args, failure, attempt}}
    end
  end

  defp evaluated_again(_script, attempt, args, failure), do: {:error, {args, failure, attempt}}

  @doc """
  Asks the API server to create `manifest` in `namespace` as `user`, without creating it.

  Returns `:allowed`, `{:forbidden, message}` when authorization refuses `user`, `{:denied,
  policy}` when the ValidatingAdmissionPolicy named `policy` refuses the request after
  authorization allowed it, or `{:error, output}` for any other failure. Another admission
  controller's rejection (PodSecurity, a quota) also says "is forbidden", but only after
  authorization has allowed the request, so it is an error here, not a refusal.
  """
  @spec create_as(String.t(), String.t(), map(), Path.t()) ::
          :allowed | {:forbidden, String.t()} | {:denied, String.t()} | {:error, String.t()}
  def create_as(user, namespace, manifest, dir),
    do: as(user, ["-n", namespace, "create", "--dry-run=server", "-f", write!(manifest, dir)])

  @doc """
  Asks the API server to create each of `manifests` in `namespace` as `user`, as `create_as/4`
  does one, and returns each answer, in order, from a single `kubectl`.

  For a test that asks many: each `kubectl` is a process to start, and a test making dozens of them
  one after another ran past ExUnit's minute while the cluster tests ran four at a time (#978).
  kubectl makes every request even when one is refused, and names the file of each one refused,
  except when a single one is refused as invalid: it then prints that refusal alone, naming no
  file, and then each of the others is asked again alone to find it.
  """
  @spec create_each_as(String.t(), String.t(), [map()], Path.t()) ::
          [:allowed | {:forbidden, String.t()} | {:denied, String.t()} | {:error, String.t()}]
  def create_each_as(user, namespace, manifests, dir) do
    paths = Enum.map(manifests, &write!(&1, dir))
    files = Enum.flat_map(paths, &["-f", &1])

    args = ["--as", user, "-n", namespace, "create", "--dry-run=server" | files]
    {stdout, stderr, status} = kubectl_stdout(args)
    refusals = refusals_by_file(stderr, paths)
    created = length(Regex.scan(~r/ created \(server dry run\)$/m, stdout))

    # One refusal named nowhere: kubectl's lone Invalid. Any other failure is left to the check.
    lone? = status != 0 and refusals == %{} and created == length(paths) - 1

    answers =
      for path <- paths do
        case Map.fetch(refusals, path) do
          {:ok, refusal} ->
            authorization({refusal, 1}, user)

          :error when lone? ->
            as(user, ["-n", namespace, "create", "--dry-run=server", "-f", path])

          :error ->
            :allowed
        end
      end

    # Every request kubectl answered without naming its file was made, so none was lost.
    allowed = Enum.count(answers, &(&1 == :allowed))

    if created != allowed or status == 0 != (allowed == length(paths)) do
      ExUnit.Assertions.flunk(
        redacted(
          "kubectl #{Enum.join(args, " ")} exited #{status}, creating #{created} of " <>
            "#{length(paths)}, #{allowed} named in no error:\n#{stdout}\nstderr:\n#{stderr}"
        )
      )
    end

    answers
  end

  # What kubectl wrote about each file it named, from the line naming it to the next such line. A
  # file is matched by its name, which write!/2 makes unique and plain: kubectl quotes the path as
  # Go does, escaping a quote or a backslash in it.
  defp refusals_by_file(stderr, paths) do
    {refusals, _current} =
      stderr
      |> String.split("\n")
      |> Enum.reduce({%{}, nil}, fn line, {refusals, current} ->
        case Enum.find(paths, &String.contains?(line, Path.basename(&1) <> ~s("))) do
          nil when current == nil -> {refusals, nil}
          nil -> {Map.update!(refusals, current, &(&1 <> "\n" <> line)), current}
          path -> {Map.update(refusals, path, line, &(&1 <> "\n" <> line)), path}
        end
      end)

    refusals
  end

  @doc """
  Runs `kubectl` as `user` with `args`, which should include `--dry-run=server` for a write the
  test does not want made, and reads the answer as `create_as/4` does. The verb in a refusal is
  whatever `args` asks for.
  """
  @spec as(String.t(), [String.t()]) ::
          :allowed | {:forbidden, String.t()} | {:denied, String.t()} | {:error, String.t()}
  def as(user, args), do: kubectl(["--as", user | args]) |> authorization(user)

  @doc """
  Writes `manifest` as JSON to a new file, for `kubectl -f`, and returns its path: in `dir`, or,
  when `dir`'s path has a comma, which `kubectl -f` would split it on, in `_build/cluster-tests`.
  """
  @spec write!(map(), Path.t()) :: Path.t()
  def write!(manifest, dir) do
    dir = if String.contains?(dir, ","), do: Path.expand("_build/cluster-tests"), else: dir
    File.mkdir_p!(dir)
    path = Path.join(dir, "manifest-#{System.unique_integer([:positive])}.json")
    File.write!(path, Jason.encode!(manifest))
    path
  end

  @doc """
  Polls `fun` once a second, up to `seconds` times, until it returns something truthy, and returns
  that; fails the test with `what` otherwise.
  """
  @spec await(String.t(), pos_integer(), (-> result)) :: result when result: term()
  def await(what, seconds, fun) do
    Enum.find_value(1..seconds, fn attempt ->
      if attempt > 1, do: Process.sleep(1_000)
      fun.()
    end) || ExUnit.Assertions.flunk("#{what} within #{seconds} s")
  end

  @doc """
  Waits until the operator says that the `EhosEnvironment` `name` is `Ready: True`, which it does
  only once everything it makes for the environment is in place, its network rules among them, and
  returns that condition. Fails the test after `seconds` with the last condition read, or
  kubectl's error.
  """
  @spec await_environment_ready(String.t(), pos_integer()) :: map()
  def await_environment_ready(name, seconds \\ 60) do
    Enum.reduce_while(1..seconds, nil, fn attempt, _last ->
      if attempt > 1, do: Process.sleep(1_000)

      case environment_ready(name) do
        {:ok, %{"status" => "True"} = condition} -> {:halt, {:ready, condition}}
        last -> {:cont, last}
      end
    end)
    |> ready_or_flunk(name, seconds)
  end

  defp ready_or_flunk({:ready, condition}, _name, _seconds), do: condition

  # The operator writes the condition: its last lines say why it did not.
  defp ready_or_flunk(last, name, seconds) do
    operator = ["-n", namespace(), "logs", "deploy/ehos-operator", "-c", "operator", "--tail=40"]

    ExUnit.Assertions.flunk(
      redacted(
        "#{name} was not Ready within #{seconds} s; its Ready condition: #{inspect(last)}\n" <>
          "EHOS's operator's last 40 lines:\n" <> settling_log(operator, fn _line -> true end)
      )
    )
  end

  # kubectl merges its warnings into the output: the condition is its last line, nil while the
  # environment has none.
  defp environment_ready(name) do
    case kubectl([
           "-n",
           namespace(),
           "get",
           "ehosenvironment",
           name,
           "-o",
           ~S'jsonpath={.status.conditions[?(@.type=="Ready")]}'
         ]) do
      {output, 0} -> {:ok, condition(last_line(output))}
      {output, status} -> {:error, redacted("kubectl exited #{status}: #{last_line(output)}")}
    end
  end

  defp condition(json) do
    case Jason.decode(json) do
      {:ok, %{} = condition} -> condition
      _none -> nil
    end
  end

  @doc """
  Waits until the operator holds its rights in the environment's namespace `managed`, and fails the
  test after 90 s.

  The operator makes the namespace first and the RoleBinding that gives it its rights there second,
  so a namespace that exists does not yet say that the operator may write in it. Only that
  RoleBinding's role lets it create a NetworkPolicy.
  """
  @spec await_operator_rights(String.t()) :: true
  def await_operator_rights(managed) do
    what = "the operator held no rights in #{managed}"
    deadline = System.monotonic_time(:second) + 90

    # Each question is bounded, and so is the whole wait: a question that hangs would otherwise
    # hold `await/3` past its 90 tries.
    await(what, 90, fn ->
      if System.monotonic_time(:second) > deadline,
        do: ExUnit.Assertions.flunk("#{what} within 90 s")

      can_i?(service_account("operator"), "create", "networkpolicies.networking.k8s.io", managed,
        request_timeout: "5s"
      )
    end)
  end

  @doc """
  Asks whether `user` may `verb` `resource` in `namespace`, as the API server decides it.

  A bound on the request is given with `request_timeout:`, such as `"5s"`, and a request that runs
  out answers no. A subresource is named with `subresource:`. Written as `resource/status`, kubectl
  would read `status` as the name of an object instead. For a resource of no namespace, such as nodes,
  kubectl still asks in `namespace`, where a RoleBinding may answer yes for a request the API
  server refuses. The warning kubectl prints then, before its answer, is skipped.
  """
  @spec can_i?(String.t(), String.t(), String.t(), String.t(), keyword()) :: boolean()
  def can_i?(user, verb, resource, namespace, opts \\ []) do
    subresource = for s <- List.wrap(opts[:subresource]), do: "--subresource=" <> s
    timeout = for t <- List.wrap(opts[:request_timeout]), do: "--request-timeout=" <> t
    args = ["auth", "can-i", verb, resource, "--as", user, "-n", namespace | subresource]

    case kubectl(args ++ timeout) do
      {output, 0} -> output |> String.split("\n", trim: true) |> List.last() == "yes"
      {_output, _refused} -> false
    end
  end

  @doc """
  Asks whether `user` may do each of `checks`, as `can_i?/5` asks one, and returns each check with
  its answer, in order, from a single `kubectl`: one SelfSubjectAccessReview per check, made as
  `user`, which is what `kubectl auth can-i` makes. A test asking dozens would otherwise start a
  process for each (#978).

  A check is `{verb, resource, namespace}`, or `{verb, resource, namespace, opts}`, where `opts`
  may name a `:subresource` and the object's `:name`. A service account is asked with the groups
  the API server gives it.
  Unlike `kubectl auth can-i`, nothing looks the resource up: one outside the core API group is
  named with its group, `nodes.metrics.k8s.io`, or the review asks about a core resource of that
  name, which no one holds, and is refused. The namespace is asked about as given, as kubectl
  asks it also for a resource of no namespace. Give `""` where the real request names no
  namespace, as that request is authorized without one: for a resource of no namespace, such as
  nodes, and for a list of a namespaced resource across all namespaces.
  """
  @spec can_i_each(String.t(), [check], Path.t()) :: [{check, boolean()}]
        when check:
               {String.t(), String.t(), String.t()}
               | {String.t(), String.t(), String.t(), keyword()}
  def can_i_each(user, checks, dir),
    do: review_each(checks, dir, ["--as", user], "SelfSubjectAccessReview", %{})

  @doc """
  Asks, as `can_i_each/3` does, whether `group` may do each of `checks`, with no rights but the
  group's: one SubjectAccessReview per check, made by the test's own account, for a user of no
  rights of its own in `group` alone. Impersonating a group would not do: as
  `system:unauthenticated`, the impersonated user may not ask a review of its own.
  """
  @spec group_can_i_each(String.t(), [check], Path.t()) :: [{check, boolean()}]
        when check:
               {String.t(), String.t(), String.t()}
               | {String.t(), String.t(), String.t(), keyword()}
  def group_can_i_each(group, checks, dir) do
    subject = %{"user" => "ehos-access-probe", "groups" => [group]}
    review_each(checks, dir, [], "SubjectAccessReview", subject)
  end

  defp review_each(checks, dir, as, kind, subject) do
    reviews =
      for check <- checks do
        %{
          "apiVersion" => "authorization.k8s.io/v1",
          "kind" => kind,
          "spec" => Map.put(subject, "resourceAttributes", resource_attributes(check))
        }
      end

    list = %{"apiVersion" => "v1", "kind" => "List", "items" => reviews}

    # A review writes nothing, so it is not a dry run. kubectl prints each answer as a document.
    answered =
      (as ++ ["create", "-f", write!(list, dir), "-o", "yaml"])
      |> kubectl_stdout!()
      |> YamlElixir.read_all_from_string!()

    if length(answered) != length(reviews) do
      ExUnit.Assertions.flunk("Asked #{length(reviews)} reviews, answered #{length(answered)}")
    end

    for {check, review, answer} <- Enum.zip([checks, reviews, answered]) do
      asked = review["spec"]["resourceAttributes"]

      # The answers come in the order asked; each repeats its question, so this is checked.
      if Map.take(answer["spec"]["resourceAttributes"], Map.keys(asked)) != asked do
        ExUnit.Assertions.flunk("Asked #{inspect(asked)}, answered #{inspect(answer)}")
      end

      {check, answer["status"]["allowed"] == true}
    end
  end

  defp resource_attributes({verb, resource, namespace}),
    do: resource_attributes({verb, resource, namespace, []})

  defp resource_attributes({verb, resource, namespace, opts}) do
    {resource, group} =
      case String.split(resource, ".", parts: 2) do
        [resource, group] -> {resource, group}
        [resource] -> {resource, ""}
      end

    # The API server leaves an empty field out of the answer, so the question does too.
    %{
      "verb" => verb,
      "resource" => resource,
      "group" => group,
      "namespace" => namespace,
      "subresource" => Keyword.get(opts, :subresource, ""),
      "name" => Keyword.get(opts, :name, "")
    }
    |> Map.reject(fn {_key, value} -> value == "" end)
  end

  @doc "An `EhosEnvironment` manifest named `name`."
  @spec environment(String.t()) :: map()
  def environment(name) do
    %{
      "apiVersion" => "#{Ehos.Cluster.group()}/v1alpha1",
      "kind" => "EhosEnvironment",
      "metadata" => %{"name" => name},
      "spec" => %{"type" => "ephemeral"}
    }
  end

  @doc """
  A GET through the cluster's ingress, at `https://ehos.localhost`, verified against the cluster's
  CA (D-45). Fails the test when no response arrives.
  """
  @spec get(String.t()) :: Req.Response.t()
  def get(path) do
    case request(path) do
      {:ok, response} ->
        response

      {:error, exception} ->
        ExUnit.Assertions.flunk("GET #{path}: #{Exception.message(exception)}")
    end
  end

  @doc """
  A request through the cluster's ingress, a GET unless `method:` says otherwise, with `body:` and
  more `headers:` if given, returning Req's result. Redirects are followed unless `redirect: false`.

  It connects to this machine's port 443 and verifies the certificate for `ehos.localhost`, so it
  does not depend on how this machine resolves `*.localhost`. With `ca: false` it verifies against
  the system's authorities only, which do not know the cluster's CA.

  A GET or HEAD that meets a gateway error (502, 503, 504) or a failed connection is retried, five
  times a second apart: just after an install or an Ingress change, Traefik takes a few seconds to
  route to the pod. Any other method is retried only when its connection was refused, so before
  anything was sent: EHOS may have acted on a request whose answer was a gateway error or never
  came, and a test would then see the effect twice (#836). A certificate that does not verify is
  not retried. With `retry: false` nothing is, for a test of what the address answers while EHOS
  is unavailable.
  """
  @spec request(String.t(), keyword()) :: {:ok, Req.Response.t()} | {:error, Exception.t()}
  def request(path, opts \\ []) do
    transport_opts = if Keyword.get(opts, :ca, true), do: [cacertfile: ca_file()], else: []
    retry = if Keyword.get(opts, :retry, true), do: &retry?/2, else: false

    Req.request(
      [
        method: Keyword.get(opts, :method, :get),
        url: "https://127.0.0.1:#{cluster().https_port}#{path}",
        headers: [{"host", Cluster.host()} | Keyword.get(opts, :headers, [])],
        connect_options: [hostname: Cluster.host(), transport_opts: transport_opts],
        retry: retry,
        retry_delay: 1_000,
        max_retries: 5,
        retry_log_level: false,
        receive_timeout: Keyword.get(opts, :receive_timeout, 5_000)
      ] ++ Keyword.take(opts, [:body, :redirect, :into])
    )
  end

  @doc """
  A file holding the certificate of the cluster's CA, read from the cluster once per test run.
  Never its key. It is `_build/k3d/ca.crt`, the file `mix ehos.cluster deploy` writes, rewritten
  from the cluster so it is never a stale one, and inside the repository rather than a shared
  temporary directory, where another user could put a link in its place.
  """
  @spec ca_file() :: Path.t()
  def ca_file do
    case :persistent_term.get({__MODULE__, :ca_file}, nil) do
      nil -> written_ca_file()
      path -> path
    end
  end

  defp written_ca_file do
    pem = cluster_ca_certificate()
    path = Cluster.ca_file()
    File.mkdir_p!(Path.dirname(path))
    # Async modules may write it at once (D-183): each writes a file of its own and renames it, so
    # no reader sees one half written.
    partial = "#{path}.#{System.unique_integer([:positive])}"
    File.write!(partial, pem)
    File.rename!(partial, path)
    :persistent_term.put({__MODULE__, :ca_file}, path)
    path
  end

  defp cluster_ca_certificate do
    case Cluster.ca_certificate() do
      {:ok, pem} -> pem
      {:error, message} -> ExUnit.Assertions.flunk("The cluster's CA: #{message}")
    end
  end

  @doc false
  # Whether `request/2` sends `request` again after `result` (#836). Public for its test only. Not
  # Req's `:safe_transient`, which retries EHOS's own 408, 429 and 500 and never a refused POST.
  @spec retry?(Req.Request.t(), Req.Response.t() | Exception.t()) :: boolean()
  def retry?(%Req.Request{method: method}, result) when method in [:get, :head],
    do: gateway_error?(result)

  def retry?(_request, %Req.TransportError{reason: :econnrefused}), do: true
  def retry?(_request, _result), do: false

  defp gateway_error?(%Req.Response{status: status}), do: status in 502..504
  defp gateway_error?(%Req.TransportError{reason: {:tls_alert, _alert}}), do: false
  defp gateway_error?(%Req.TransportError{}), do: true
  defp gateway_error?(_exception), do: false

  defp authorization({_output, 0}, _user), do: :allowed

  defp authorization({output, _status}, user) do
    cond do
      output =~ ~r/User "#{Regex.escape(user)}" cannot \w+ resource/ ->
        {:forbidden, output}

      match =
          Regex.run(
            ~r/ValidatingAdmissionPolicy '([^']+)' with binding '[^']+' denied request/,
            output
          ) ->
        {:denied, Enum.at(match, 1)}

      true ->
        {:error, output}
    end
  end

  # A custom script passes no target to the probe: its line names its own.
  defp report_refusal(output, ns, target, port) do
    to = if target == "", do: "", else: " to #{target}:#{port}"

    for [line] <- Regex.scan(~r/^.*blocked after \d+ s$/m, output) do
      IO.puts("probe in #{ns}#{to}: #{line}")
    end
  end

  # The bash function every probe's script starts with, as `probe/6` describes it. bash's SECONDS
  # counts from the script's start, the probe's wait of five seconds included.
  @refused """
  refused() {
    while true; do
      if ! timeout 3 bash -c "< /dev/tcp/$1/$2"; then
        sleep 1
        if ! timeout 3 bash -c "< /dev/tcp/$1/$2"; then return 0; fi
      fi
      if [ "$SECONDS" -ge 35 ]; then return 1; fi
      sleep 2
    done
  }
  """

  @doc """
  Runs EHOS's own image, by digest, restricted, in `ns`: it resolves the API server's name and
  tries `target`'s `port` directly, then returns what it printed: `dns-ok`, then `reached` or
  `blocked` (with `until_blocked: true`, `blocked after N s`). The pod carries `labels`, which
  network rules may select it by, and, with `owner:`, an owner reference that controls it: a pod
  carrying a workload's selector labels with no controller of its own is adopted and deleted by
  that workload's controller. With `as:`, it is created as that
  user: in an environment, only the operator's workloads' controllers may make a pod with an
  application's labels (#454). With `script:`, the pod runs that bash script instead, after the same
  wait, and `target` and `port` are not used. With `memory:`, its container's memory limit is that
  instead of 128Mi. With `until_blocked: true`, it tries the connection as `refused HOST PORT`
  does, below; a `script:` calls `refused` itself, and is refused with the option.

  kube-router programs a new pod's rules a moment after the pod starts, and a connection in that
  moment gets through (G-23): measured on k3s 1.36.4, the first attempt, at once, did; every one
  from two seconds on was refused. The probe waits five seconds, so it tests the rules, not the
  race. Under the load of CI's Cluster job a connection once got through after five seconds
  (#2057). So every script starts with the bash function `refused HOST PORT`: it tries the
  connection until 2 attempts in a row, a second apart, are refused, and returns 0 then; it
  returns 1 when a connection still gets through about 35 s after the script started (a last
  attempt can end some seconds later). It tries at least once.

  A probe whose own namespace or labels hold the rule that refuses it uses `refused`, and so
  tests that the rule refuses the connection once it is in place. A probe that only the target's
  rules refuse tries once: a new pod is outside the target's allowed peers from its start, so a
  late refusal there would be another fault. A probe that expects to get through tries once
  too, unless the target's rules must first learn the new pod's address, which they do only at
  kube-router's next sync (#2286): such a probe tries again for a bound.
  Each `blocked after N s` is also printed to the test run's output, with the namespace and the
  target, so CI's log shows how long a new pod waited for its rules; N counts the probe's wait
  of five seconds and the attempts, so it is an upper bound.
  """
  @spec probe(String.t(), String.t(), pos_integer(), Path.t(), map(), keyword()) :: String.t()
  def probe(ns, target, port, dir, labels \\ %{}, opts \\ []) do
    image =
      kubectl!([
        "-n",
        namespace(),
        "get",
        "deployment",
        "ehos-operator",
        "-o",
        "jsonpath={.spec.template.spec.containers[0].image}"
      ])
      |> last_line()

    pod = "probe-#{System.unique_integer([:positive])}"

    script = @refused <> "sleep 5\n" <> probe_script(target, port, opts)

    manifest = %{
      "apiVersion" => "v1",
      "kind" => "Pod",
      "metadata" =>
        %{"name" => pod, "labels" => labels}
        |> then(&if(opts[:owner], do: Map.put(&1, "ownerReferences", [opts[:owner]]), else: &1)),
      "spec" => %{
        "restartPolicy" => "Never",
        "automountServiceAccountToken" => false,
        "securityContext" => %{
          "runAsNonRoot" => true,
          "runAsUser" => 65_534,
          "seccompProfile" => %{"type" => "RuntimeDefault"}
        },
        "containers" => [
          %{
            "name" => "probe",
            "image" => image,
            "command" => ["bash", "-c", script],
            # Small and fixed, rather than the environment's defaults, so probes fit beside the
            # workloads of an ephemeral environment's quota.
            "resources" => %{
              "requests" => %{"cpu" => "10m", "memory" => "32Mi", "ephemeral-storage" => "16Mi"},
              "limits" => %{
                "memory" => Keyword.get(opts, :memory, "128Mi"),
                "ephemeral-storage" => "64Mi"
              }
            },
            "securityContext" => %{
              "allowPrivilegeEscalation" => false,
              "capabilities" => %{"drop" => ["ALL"]}
            }
          }
        ]
      }
    }

    path = write!(manifest, dir)

    as = if opts[:as], do: ["--as", opts[:as]], else: []

    # A new namespace's default service account appears a moment after it. The last refusal is
    # said, so a probe the cluster will not run says why.
    created =
      Enum.reduce_while(1..20, nil, fn _attempt, _last ->
        case kubectl(as ++ ["-n", ns, "create", "-f", path]) do
          {_output, 0} ->
            {:halt, :created}

          {output, _status} ->
            Process.sleep(1000)
            {:cont, output}
        end
      end)

    if created != :created,
      do: flunk("the probe could not be created in #{ns} within 20 s: #{created}")

    try do
      await("the probe in #{ns} did not finish", 90, fn ->
        kubectl!(["-n", ns, "get", "pod", pod, "-o", "jsonpath={.status.phase}"])
        |> last_line()
        |> Kernel.in(["Succeeded", "Failed"])
      end)

      kubectl!(["-n", ns, "logs", pod])
      |> tap(&report_refusal(&1, ns, target, port))
    after
      # A probe in a namespace that outlives the test, ehos-system and `default` among them, is not
      # left behind, also when it did not finish.
      _deleted = kubectl(["-n", ns, "delete", "pod", pod, "--wait=false"])
    end
  end

  @dns_ok "getent hosts kubernetes.default.svc.cluster.local > /dev/null && echo dns-ok\n"

  defp probe_script(target, port, opts) do
    case {opts[:script], Keyword.get(opts, :until_blocked, false)} do
      {nil, until_blocked} -> @dns_ok <> tried(target, port, until_blocked)
      {script, false} -> script
      {_script, true} -> raise ArgumentError, "until_blocked: needs the probe's own script"
    end
  end

  defp tried(target, port, true),
    do:
      "if refused '#{target}' '#{port}'; then echo \"blocked after ${SECONDS} s\"; " <>
        "else echo reached; fi\n"

  defp tried(target, port, false),
    do:
      "if timeout 3 bash -c '< /dev/tcp/#{target}/#{port}'; then echo reached; " <>
        "else echo blocked; fi\n"

  @doc """
  Runs `script`, a path from the repository's root, in the governance container with
  `bin/ehos eval`, which holds the signing keys and reads `config/runtime.exs` as the server
  does. Before it come `bindings`, each a variable bound to its value, `administrator.exs` and
  `environment.exs`.
  The script prints one line, `<marker> <json>`: the JSON, decoded, is returned.

  What a failure prints can reach CI's log, so its output is shown without that line, credentials
  or sign-in links.

  A script may wait for a deployment to be active, and fail when it is not. While it runs, the
  applications' pods that are not ready are read every 30 seconds (`pods_after/3`), as
  `await_deployment/3` reads its own: a failure prints the last read, since the operator takes a
  rollout that misses its deadline down with its logs (#2797).
  """
  @spec governance_eval!(Path.t(), String.t(), keyword()) :: term()
  def governance_eval!(script, marker, bindings) do
    # The same way `mix ehos.server.check` runs them, kept in one place.
    Task.async(fn -> ServerCheck.governance_eval(&kubectl/1, script, marker, bindings) end)
    |> evaluated(pods_schedule(System.monotonic_time(:second)))
    |> eval_or_flunk()
  end

  defp evaluated(task, pods) do
    case Task.yield(task, :timer.seconds(5)) do
      {:ok, result} ->
        {result, pods}

      nil ->
        evaluated(task, pods_after(System.monotonic_time(:second), pods, &unready_pods/0))

      {:exit, reason} ->
        exit(reason)
    end
  end

  defp eval_or_flunk({{:ok, decoded}, _pods}), do: decoded

  defp eval_or_flunk({{:error, message}, {_read_at, kept}}),
    do: ExUnit.Assertions.flunk(eval_failed(message, pods_text(kept)))

  @doc """
  What `governance_eval!/3` fails with: the script's own message, and the text it kept of the
  applications' pods that were not ready while it ran (`kept_pods/2`), each credential cut out.
  """
  @spec eval_failed(String.t(), String.t() | nil) :: String.t()
  def eval_failed(message, nil), do: redacted(message)

  def eval_failed(message, pods) do
    redacted(
      message <>
        "\nThe applications' pods that were not ready, as last seen while the script ran:\n" <>
        pods
    )
  end

  # Every workload the operator made, in any environment, whose pod is not ready: the two made last.
  defp unready_pods do
    {managed_by, operator} = Environment.managed_by()
    selector = "#{managed_by}=#{operator},app.kubernetes.io/component=workload"

    case kubectl_stdout([
           "get",
           "pods",
           "--all-namespaces",
           "--request-timeout=10s",
           "--selector",
           selector,
           "-o",
           "json"
         ]) do
      {stdout, _stderr, 0} ->
        stdout |> unready() |> Enum.take(2) |> pods_read()

      {_stdout, stderr, status} ->
        {:unread, "The applications' pods were unread (#{status}): #{last_line(stderr)}"}
    end
  end

  @doc """
  The pods, as `{namespace, "pod/<name>"}`, that `json`, the output of `kubectl get pods -o json`,
  shows not ready, the one made last first: not finished, not being deleted, and with no
  `Ready` condition that is `True`. None when the output is no JSON.
  """
  @spec unready(String.t()) :: [pod()]
  def unready(json) do
    case Jason.decode(json) do
      {:ok, %{"items" => pods}} ->
        pods
        |> Enum.filter(&unready?/1)
        |> Enum.sort_by(&get_in(&1, ["metadata", "creationTimestamp"]), :desc)
        |> Enum.map(&pod_name/1)

      _other ->
        []
    end
  end

  defp unready?(%{"metadata" => %{"deletionTimestamp" => _deleting}}), do: false

  # An evicted or finished pod stays until the cluster collects it, and is not starting.
  defp unready?(%{"status" => %{"phase" => phase}}) when phase in ["Succeeded", "Failed"],
    do: false

  defp unready?(pod) do
    conditions = get_in(pod, ["status", "conditions"]) || []
    not Enum.any?(conditions, &match?(%{"type" => "Ready", "status" => "True"}, &1))
  end

  defp pod_name(%{"metadata" => %{"namespace" => namespace, "name" => name}}),
    do: {namespace, "pod/" <> name}

  @doc """
  Fails the test unless the cluster holds the pull credential for `image`, a private image on
  ghcr.io, which `mix ehos.cluster deploy` copies into each environment's namespace.
  """
  @spec require_pull_credential!(String.t()) :: :ok
  def require_pull_credential!(image) do
    case kubectl(["-n", namespace(), "get", "secret", "ehos-pull-credential", "-o", "name"]) do
      {_output, 0} ->
        :ok

      {_output, _status} ->
        ExUnit.Assertions.flunk(
          "#{image} is private: create the Secret ehos-pull-credential in #{namespace()}, then " <>
            "run mix ehos.cluster deploy (docs/DEVELOPMENT.md, \"A private registry\")"
        )
    end
  end

  @doc """
  The state and failure of each of `deployments`, maps with an `"id"` as
  `test/support/cluster/deployments.exs` prints them, read from the governance plane's database
  in its pod, by id.
  """
  @spec deployment_states([map()]) :: %{String.t() => map()}
  def deployment_states(deployments) do
    governance_eval!("test/support/cluster/deployments.exs", "DEPLOYMENTS",
      action: "states",
      ids: Enum.map(deployments, & &1["id"])
    )
  end

  @doc """
  Removes the ephemeral environment `name`, of no application, as the release command does, which
  takes it down whole: every deployment there withdrawn and its data dropped (D-133). A test that
  made one removes it when it is done, so its copies stop holding the `trial` database's
  connections; one a dead run left expires. Nothing when it is not there.
  """
  @spec remove_environment(String.t()) :: map()
  def remove_environment(name) do
    governance_eval!("test/support/cluster/deployments.exs", "DEPLOYMENTS",
      action: "remove",
      environment: name
    )
  end

  @doc """
  Waits until `deployment` is in `state`, looking every five seconds; fails the test past `bound`
  seconds, with the state and failure it was last in, and what its application's pods last showed
  (`pods_after/3`).

  Each look reads the row with `psql` in the governance database's primary pod, not with a
  release command in the governance pod (`deployment_states/1`): that starts a second BEAM beside
  the server, in a container of 512Mi and one CPU, every five seconds for up to ten minutes, and
  the failover tier's node stalled under such load (#2164). A look that fails, as while a test
  replaces the database, counts as not yet, and the last one is said if the bound passes.

  The pods are read while the wait goes on, every 30 seconds (`pods_after/3`), because the
  operator scales a rollout that misses its deadline to zero, and their logs go with them long
  before the bound passes (#2797). A read that finds no pod, or fails, keeps the one before it.
  """
  @spec await_deployment(map(), String.t(), pos_integer()) :: true
  def await_deployment(deployment, state, bound) do
    now = System.monotonic_time(:second)
    deployment_by(deployment["id"], state, {bound, now + bound}, pods_schedule(now))
  end

  @doc """
  What a wait that starts at `now` keeps of its application's pods: nothing yet, and its first
  read due #{@pods_every} seconds later. `now` is the VM's monotonic clock, which is below zero on
  Linux and macOS.
  """
  @spec pods_schedule(integer()) :: {integer(), kept()}
  def pods_schedule(now), do: {now + @pods_every, []}

  # A deadline in seconds, not a count of looks: a look at a stalled node can take 20 s of its own.
  # The last pause is cut to the time left, so a state reached just before the deadline is seen.
  defp deployment_by(id, state, bound, pods) do
    deployment_state(id) |> looked(id, state, bound, pods)
  end

  defp looked({:ok, state, _failure, _workload}, _id, state, _bound, _pods), do: true

  defp looked(last, id, state, {bound, deadline}, {read_at, kept}) do
    now = System.monotonic_time(:second)

    case deadline - now do
      left when left <= 0 ->
        ExUnit.Assertions.flunk(
          not_reached(id, state, bound, last, pods_text(kept_pods(kept, pods_now(last))))
        )

      left ->
        pods = pods_after(now, {read_at, kept}, fn -> pods_now(last) end)
        Process.sleep(:timer.seconds(min(left, 5)))
        deployment_by(id, state, {bound, deadline}, pods)
    end
  end

  @doc """
  What a wait keeps of the pods after a look at `now`, given when its next read is due and what
  it kept: `read` runs once the read is due, and the next is due #{@pods_every} seconds later.
  `now` is the VM's monotonic clock, which may be negative.
  """
  @spec pods_after(integer(), {integer(), kept()}, (-> pods_read())) :: {integer(), kept()}
  def pods_after(now, {read_at, kept}, read) when now >= read_at,
    do: {now + @pods_every, kept_pods(kept, read.())}

  def pods_after(_now, pods, _read), do: pods

  defp look_said({:ok, state, failure, _workload}), do: {:ok, state, failure}
  defp look_said(unread), do: unread

  defp pods_now({:ok, _state, _failure, {environment, application}}),
    do: application_pods(environment, application)

  defp pods_now(_unread), do: :none

  # What the pods of `application`'s workload in `environment` show now: for each of its first two
  # pods, its description, with its events, and the last lines of each container's log, the
  # container's that ran before it too, bounded in lines and bytes. Unredacted: only
  # `not_reached/5` prints it. Each call is bounded, so a node that stalls costs a wait seconds.
  defp application_pods(environment, application) do
    namespace = Ehos.Cluster.environment_namespace(environment)

    selector =
      %{application: application, environment: environment}
      |> Workload.selector()
      |> Enum.map_join(",", fn {label, value} -> "#{label}=#{value}" end)

    case kubectl_stdout(
           ["-n", namespace, "get", "pods", "--request-timeout=10s"] ++
             ["--selector", selector, "-o", "name"]
         ) do
      {stdout, _stderr, 0} ->
        stdout
        |> String.split("\n", trim: true)
        |> Enum.take(2)
        |> Enum.map(&{namespace, &1})
        |> pods_read()

      {_stdout, stderr, status} ->
        {:unread, "The pods in #{namespace} were unread (#{status}): #{last_line(stderr)}"}
    end
  end

  defp pods_read([]), do: :none

  defp pods_read(pods) do
    {:pods,
     Enum.map(pods, fn {namespace, pod} = key ->
       read = &pod_read(["-n", namespace, &1, pod, "--request-timeout=10s" | &2])
       # One container with no log, as an init container has no earlier run, stops kubectl's
       # read of the others unless it ignores the error. No byte bound: kubectl's keeps the first
       # bytes of the last lines, and the last ones say why a container stopped.
       logs = ["--all-containers", "--ignore-errors", "--tail=100"]

       {key,
        "#{namespace}/#{pod}, its description:\n" <>
          read.("describe", []) <>
          "\nIts containers' last 100 lines:\n" <>
          read.("logs", ["--prefix" | logs]) <>
          "\nThe last 100 lines of the containers that ran before them:\n" <>
          read.("logs", ["--prefix", "--previous" | logs])}
     end)}
  end

  # What kubectl printed before it failed is kept: it may be some containers' logs.
  defp pod_read(args) do
    case kubectl_stdout(args) do
      {stdout, _stderr, 0} ->
        long_lines_out(stdout)

      {stdout, stderr, status} ->
        long_lines_out(stdout) <> "\nunread (#{status}): #{last_line(stderr)}"
    end
  end

  @doc """
  `text` with each line longer than #{@longest_line} bytes left out whole, and said so: a log's lines
  are bounded in number, not in size. A line is never cut, so no part of a credential that
  `redacted/1` would no longer know stays.
  """
  @spec long_lines_out(String.t()) :: String.t()
  def long_lines_out(text) do
    text
    |> String.split("\n")
    |> Enum.map_join("\n", fn
      line when byte_size(line) > @longest_line -> "[a line of #{byte_size(line)} bytes]"
      line -> line
    end)
  end

  @doc """
  What a wait keeps, given what it kept and what a read found now: the pods it read, then the
  ones it kept that this read did not find, as after the operator scaled a workload to zero, at
  most #{@pods_kept}. A read that fails keeps what was kept, and says why only when nothing was.
  """
  @spec kept_pods(kept(), pods_read()) :: kept()
  def kept_pods(kept, {:pods, read}) do
    read_now = Enum.map(read, &elem(&1, 0))
    earlier = Enum.reject(kept, fn {pod, _text} -> pod == :unread or pod in read_now end)
    Enum.take(read ++ earlier, @pods_kept)
  end

  def kept_pods([], {:unread, why}), do: [{:unread, why}]
  def kept_pods(kept, _none_or_unread), do: kept

  @doc "The text of the pods a wait kept, the most recently read first, or nil when it kept none."
  @spec pods_text(kept()) :: String.t() | nil
  def pods_text([]), do: nil
  def pods_text(kept), do: Enum.map_join(kept, "\n", &elem(&1, 1))

  @doc """
  What a wait for deployment `id` to be in `state` fails with past `bound` seconds: its last look,
  a deployment's row or why it was unread, and the pods' text it kept (`kept_pods/2`), each
  credential cut out (`redacted/1`).
  """
  @spec not_reached(
          String.t(),
          String.t(),
          pos_integer(),
          {:ok, String.t(), String.t(), {String.t(), String.t()}} | {:unread, String.t()},
          String.t() | nil
        ) ::
          String.t()
  def not_reached(id, state, bound, last, pods) do
    redacted(
      "#{id} was not #{state} within #{bound} s; last look: #{inspect(look_said(last))}\n" <>
        workload_report(pods)
    )
  end

  defp workload_report(nil), do: "Its application's pods: none was seen while the wait went on."

  defp workload_report(pods),
    do: "Its application's pods, as last seen while the wait went on:\n" <> pods

  # Each call is bounded, so a look at a node that stalls fails rather than hangs. The names come
  # first: a failure may hold the separator, and none of the names can.
  defp deployment_state(id) do
    with {:ok, primary} <- governance_primary(),
         {:ok, row} <- governance_select(primary, id) do
      deployment_row(row, id)
    end
  end

  @doc """
  A deployment's row as `psql -tA` prints it: `{:ok, state, failure, {environment, application}}`,
  or `{:unread, why}` when there is no such deployment.
  """
  @spec deployment_row(String.t(), String.t()) ::
          {:ok, String.t(), String.t(), {String.t(), String.t()}} | {:unread, String.t()}
  def deployment_row(row, id) do
    case row |> String.trim() |> String.split("|", parts: 4) do
      [environment, application, state, failure] ->
        {:ok, state, failure, {environment, application}}

      _none ->
        {:unread, "no deployment #{id}"}
    end
  end

  defp governance_primary do
    case kubectl_stdout([
           "-n",
           namespace(),
           "get",
           "pods",
           "--request-timeout=10s",
           "--selector",
           "cnpg.io/cluster=ehos-governance-db,cnpg.io/instanceRole=primary",
           "-o",
           "jsonpath={.items[0].metadata.name}"
         ]) do
      {stdout, _stderr, 0} when stdout != "" -> {:ok, String.trim(stdout)}
      {_stdout, stderr, status} -> {:unread, "no primary (#{status}): #{last_line(stderr)}"}
    end
  end

  defp governance_select(primary, id) do
    sql =
      "SELECT e.name, a.name, d.state, coalesce(d.failure, '') FROM deployments d " <>
        "JOIN environments e ON e.id = d.environment_id " <>
        "JOIN applications a ON a.id = d.application_id WHERE d.id = " <> sql_literal(id)

    case kubectl_stdout(
           ["-n", namespace(), "exec", "--request-timeout=10s", primary, "-c", "postgres"] ++
             ["--", "env", "PGCONNECT_TIMEOUT=5", "PGOPTIONS=-c statement_timeout=5000"] ++
             ["psql", "-d", "ehos", "-tAc", sql]
         ) do
      {stdout, _stderr, 0} ->
        {:ok, stdout}

      {_stdout, stderr, status} ->
        {:unread, "psql in #{primary} exited #{status}: #{last_line(stderr)}"}
    end
  end

  @doc """
  `pod`, a Pod's manifest for ehos-data, made a stand-in for the data relay (D-194): an instance's
  `pg_hba` admits a data session's role from the relay's pods alone, so a test's client that signs
  in as one carries the relay's labels, and one of its own that a test excludes to find the real
  relay (`relay_selector/0`). Its first container is never ready, so the relay's Service never
  sends it the gateway's connections; CloudNativePG names a pod by its labels, ready or not.
  The relay's own network rule then holds the pod in too: it reaches the instances' PostgreSQL and
  DNS. `await_relay_address/2` waits until an instance admits it.
  """
  @spec relay_stand_in(map()) :: map()
  def relay_stand_in(pod) do
    relay = %{
      "app.kubernetes.io/name" => "ehos",
      "app.kubernetes.io/instance" => "ehos",
      "app.kubernetes.io/component" => "relay",
      @relay_stand_in => "true"
    }

    never_ready = %{"exec" => %{"command" => ["false"]}, "periodSeconds" => 60}

    pod
    |> update_in(["metadata", "labels"], &Map.merge(&1 || %{}, relay))
    |> update_in(["spec", "containers"], fn [first | rest] ->
      [Map.put(first, "readinessProbe", never_ready) | rest]
    end)
  end

  @doc "A label selector for the data relay's own pods, never a `relay_stand_in/1`."
  @spec relay_selector() :: String.t()
  def relay_selector, do: "app.kubernetes.io/component=relay,!#{@relay_stand_in}"

  @doc """
  Makes a client pod of PostgreSQL's image in ehos-data that stands in for the data relay
  (`relay_stand_in/1`), named `name`, and waits until the chart's instance `instance` admits it.
  Its container is `client`; it is deleted when the test ends. `dir` is where its manifest is
  written.
  """
  @spec relay_stand_in!(String.t(), String.t(), Path.t()) :: String.t()
  def relay_stand_in!(name, instance, dir) do
    image =
      kubectl!(["-n", @data, "get", "cluster", instance, "-o", "jsonpath={.spec.imageName}"])
      |> last_line()

    pod = %{
      "apiVersion" => "v1",
      "kind" => "Pod",
      "metadata" => %{"name" => name, "namespace" => @data, "labels" => %{}},
      "spec" => %{
        "automountServiceAccountToken" => false,
        "restartPolicy" => "Never",
        "terminationGracePeriodSeconds" => 1,
        "securityContext" => %{
          "runAsNonRoot" => true,
          "runAsUser" => 26,
          "runAsGroup" => 26,
          "seccompProfile" => %{"type" => "RuntimeDefault"}
        },
        "containers" => [
          %{
            "name" => "client",
            "image" => image,
            "imagePullPolicy" => "IfNotPresent",
            "command" => ["sleep", "infinity"],
            "resources" => %{
              "requests" => %{"cpu" => "10m", "memory" => "64Mi"},
              "limits" => %{"memory" => "256Mi"}
            },
            "securityContext" => %{
              "allowPrivilegeEscalation" => false,
              "capabilities" => %{"drop" => ["ALL"]}
            }
          }
        ]
      }
    }

    ExUnit.Callbacks.on_exit(fn ->
      kubectl(["-n", @data, "delete", "pod", name, "--ignore-not-found", "--wait=false"])
    end)

    _created = kubectl!(["-n", @data, "create", "-f", write!(relay_stand_in(pod), dir)])

    await("the relay's stand-in #{name} did not start", 180, fn ->
      kubectl_stdout!(["-n", @data, "get", "pod", name, "-o", "jsonpath={.status.phase}"])
      |> last_line() == "Running"
    end)

    await_relay_address(instance, name)
    name
  end

  @doc """
  Waits until every pod of the chart's instance `instance` admits a session's role from the pod
  `pod` in ehos-data, a `relay_stand_in/1`: CloudNativePG has written its address into
  the instance's `pg_hba` (D-194). Fails the test after 90 s.
  """
  @spec await_relay_address(String.t(), String.t()) :: true
  def await_relay_address(instance, pod) do
    ip = named_pod_ip!(@data, pod)

    pods =
      kubectl_stdout!([
        "-n",
        @data,
        "get",
        "pods",
        "-l",
        "cnpg.io/cluster=#{instance},cnpg.io/podRole=instance",
        "-o",
        "jsonpath={.items[*].metadata.name}"
      ])
      |> last_line()
      |> String.split(" ", trim: true)

    await("#{instance}'s pg_hba did not admit #{pod}'s address", 90, fn ->
      Enum.all?(pods, &admits?(&1, ip))
    end)
  end

  @role_columns Enum.join(
                  [
                    "NAME:.metadata.name",
                    "CLUSTER:.spec.cluster.name",
                    "DELETING:.metadata.deletionTimestamp",
                    ~s|SESSION:.metadata.labels.ehos\\.empowered\\.house/session|,
                    "APPLIED:.status.applied",
                    "OBSERVED:.status.observedGeneration",
                    "GENERATION:.metadata.generation",
                    "MESSAGE:.status.message"
                  ],
                  ","
                )
  @session_columns "NAME:.metadata.name,ENDING:.metadata.deletionTimestamp"

  @doc """
  Waits until CloudNativePG has nothing left to do for the sessions' roles of the chart's instance
  `instance`: no `DatabaseRole` of it in ehos-data being deleted, every session's role applied
  as its object is now, and no `EhosSession` being ended. Returns how many seconds it waited;
  past `seconds`, fails the test with what it still waited for.

  A test that times roles made at once waits for it first (#1624): CloudNativePG reconciles an
  instance's roles in turn, so the roles a module before it ended, still being dropped, would be
  counted in its times. A role of a role binding or of the keeper that waits for its Secret is
  not a session's, and holds no wait. A list that fails, on a busy API server, counts as not yet.
  """
  @spec await_roles_settled(String.t(), pos_integer()) :: non_neg_integer()
  def await_roles_settled(instance, seconds) do
    started = System.monotonic_time(:second)
    deadline = started + seconds

    case settled_by(instance, deadline) do
      :settled ->
        System.monotonic_time(:second) - started

      {:waiting, what} ->
        ExUnit.Assertions.flunk(
          redacted(
            "#{instance}'s roles did not settle within #{seconds} s: #{inspect(what)}\n" <>
              settling_logs(instance)
          )
        )
    end
  end

  # The last lines of the two operators that settle a session's role, read on a best effort:
  # CloudNativePG's are those that name `instance`.
  defp settling_logs(instance) do
    ehos = ["-n", namespace(), "logs", "deploy/ehos-operator", "-c", "operator", "--tail=40"]
    cnpg = ["-n", "cnpg-system", "logs", "deploy/cnpg-cloudnative-pg", "--tail=400"]

    "EHOS's operator's last 40 lines:\n" <>
      settling_log(ehos, fn _line -> true end) <>
      "\nCloudNativePG's lines that name #{instance}, the last 40 among its last 400:\n" <>
      settling_log(cnpg, &String.contains?(&1, instance))
  end

  defp settling_log(args, keep) do
    case kubectl_stdout(args ++ ["--request-timeout=10s"]) do
      {stdout, _stderr, 0} ->
        stdout |> String.split("\n") |> Enum.filter(keep) |> Enum.take(-40) |> Enum.join("\n")

      {_stdout, stderr, status} ->
        "unread (#{status}): #{String.trim(stderr)}"
    end
  end

  # A keyword whose value is a credential, also within a longer name (`DB_PASSWORD`,
  # `access_token`). A name that ends in `Secret` is a Secret's name, such as
  # `managingRoleSecret`, so only `client_secret` and `secret_key_base` are such keywords. In a
  # tuple, only right after `{`, as a JSON object's `"kind":"Secret",` is no keyword. Then what
  # may stand just before a credential printed alone: an escaped control character, or the end of
  # a terminal's colour.
  @secret_names "(?:password|passwd|userinfo|client_secret|secret_key_base|token)"
  @escape_before ~S"(?<=\\[ntrbf]|\[m|[\[;]\dm|[\[;]\d\dm|[\[;]\d\d\dm)"

  @doc """
  `text` with each credential a cluster test can meet cut out, for a failure message or a log line
  a test prints: a JWT, a NATS seed (an NKey seed of any kind), a PostgreSQL role's SCRAM verifier,
  a password in a URL, a keyword (`password: "…"`, `"password":"…"`, `{password,"…"}`,
  `password=…`, also as `passwd`, `client_secret` or `token`) or an inspected `URI` (`userinfo` and
  `authority`), and a password `Ehos.Operator.Binding` makes or a secret key base, printed alone or
  in base64 as a Secret's `data` holds it. A keyword's value may be a string in either quotes, a
  charlist or a binary, and its quotes may be escaped, once or more, in a JSON log line. CI's log
  keeps what a test prints, so a test prints no credential, also when a script or a crash report
  holds one. A JWT goes first: a seed's pattern inside one would leave the rest of the token.
  """
  @spec redacted(String.t()) :: String.t()
  def redacted(text) do
    text
    |> String.replace(~r/eyJ[\w-]+\.[\w-]+\.[\w-]*/, "[jwt]")
    |> String.replace(~r/(?<![A-Z2-7])S[OACUNX][A-Z2-7]{40,}/, "[seed]")
    |> String.replace(~r/SCRAM-SHA-256\$[^\s"]+/, "[verifier]")
    |> String.replace(~r{(://[^:/@\s"]*:)[^\s"]*@}, "\\1[password]@")
    |> String.replace(
      ~r/((?:\{:?"?\w*#{@secret_names}"?,|#{@secret_names}"?\s*(?::|=>))\s*(?:~c|<<)?")(?:[^"\\]++|\\.)*+/i,
      "\\1[password]"
    )
    |> String.replace(
      ~r/((?:\{:?"?\w*#{@secret_names}"?,|#{@secret_names}(?:\\*")?\s*(?::|=>))\s*')(?:[^'\\\n]++|\\++'?)*+/i,
      "\\1[password]"
    )
    # The same in a JSON log line, its quotes escaped once or more: each escape makes a run of `r`
    # backslashes before a quote `2r + 1`, so the value ends at a quote after as many backslashes as
    # the opening one, plus any number of twice that plus 2; a quote inside it has another number.
    |> String.replace(
      ~r/((?:\{:?(?:\\*")?\w*#{@secret_names}(?:\\*")?,|#{@secret_names}(?:\\*")?\s*(?::|=>))\s*(?:~c|<<)?(\\+)")(?:[^"\\]++|\\++(?!")|(?!(?:\2\2\\\\)*+\2")\\++")*+/i,
      "\\1[password]"
    )
    |> String.replace(
      ~r/((?:\{:?(?:\\*")?\w*#{@secret_names}(?:\\*")?,|#{@secret_names}(?:\\*")?\s*(?::|=>))\s*)(?:<<(?:[\d,\s.]++|\\[ntr])*+>>|\[[\d,\s]*+\])/i,
      "\\1[password]"
    )
    |> String.replace(
      ~r/(#{@secret_names}=)(?:(\\+)"(?:[^"\\]++|\\++(?!")|(?!(?:\2\2\\\\)*+\2")\\++")*+(?:(?:\2\2\\\\)*+\2"|(?="|\z))|'(?:[^'\\\n]++|\\++'?)*+'?|"(?:[^"\\]++|\\.)*+"|"[^"\n]*+|[^\s"']++(?=[\s']|\z)|[^\s"']*[^\s"'\\])/i,
      "\\1[password]"
    )
    # An inspected `URI`'s authority, plain or escaped as the keyword above, to its closing quote.
    |> then(fn text ->
      Regex.replace(
        ~r/(authority:\s*(\\*)"([^":@]*):)((?:[^"\\]++|\\++(?!")|(?!(?:\2\2\\\\)*+\2")\\++")*+(?:(?:\2\2\\\\)++(?=\2"))?)/,
        text,
        &without_password/5
      )
    end)
    # A Secret's `data`: standard base64 of such a password or key, which ends in `=`; a path
    # does not.
    |> String.replace(
      ~r/(?:(?<![\w+\/-])|#{@escape_before})(?=[\w+\/]*[A-Z])(?=[\w+\/]*[a-z])[\w+\/]{40,}+={1,2}(?![\w+\/=-])/,
      "[password]"
    )
    # `Binding.new_password/0`'s 43 characters of base64url, or `SECRET_KEY_BASE`'s 86, in a crash
    # report's arguments, also after an escape or a terminal's colour: a name in Kubernetes, which
    # has no capital, stays, but any other 32 or 64 bytes in base64url go too, such as a signing
    # key's `kid` or a hashed address.
    |> String.replace(
      ~r/(?:(?<![\w-])|#{@escape_before})(?=[\w-]*[A-Z])(?=[\w-]*[a-z])[\w-]{43}(?:[\w-]{43})?(?![\w-])/,
      "[password]"
    )
  end

  # The password runs to the last `@`; an authority whose password holds `/`, `?` or `#` ends
  # there, so its `@` is in the path. With no `@`, a user part of `[` and hex digits is an IPv6
  # host, and a value of digits alone is a host's port.
  defp without_password(_authority, head, _run, user, value) do
    cond do
      String.contains?(value, "@") ->
        head <> "[password]@" <> (value |> :string.split("@", :trailing) |> List.last())

      user =~ ~r/^\[[0-9a-fA-F]*$/ or value =~ ~r/^[0-9]*$/ ->
        head <> value

      true ->
        head <> "[password]"
    end
  end

  @doc """
  The roles of the chart's instance `instance` that CloudNativePG has not applied as their object
  is now, of any kind, by name: what it still had to do when a timed test started. A role that
  waits for its Secret is among them. A list that fails answers `{:unread, reason}`.
  """
  @spec unapplied_roles(String.t()) :: [String.t()] | {:unread, String.t()}
  def unapplied_roles(instance) do
    case listed(@data, "databaserole", @role_columns) do
      {:ok, roles} ->
        for [name, ^instance, _deleting, _session, applied, observed, generation, _message] <-
              roles,
            not (applied == "true" and observed == generation),
            do: name

      {:error, reason} ->
        {:unread, reason}
    end
  end

  defp settled_by(instance, deadline) do
    waiting = unsettled(instance)

    cond do
      waiting == [] ->
        :settled

      System.monotonic_time(:second) >= deadline ->
        {:waiting, waiting}

      true ->
        Process.sleep(1_000)
        settled_by(instance, deadline)
    end
  end

  # What still holds the wait, by name: a role being deleted, a session's role not written or not
  # applied, with the role's status, a session being ended, or a list that could not be read. No
  # spec is read whole: a session's holds its role's verifier. Sessions first: a session's
  # finalizer marks its role for deletion before the session goes, so a session gone from that
  # list has a role the next list still sees being deleted, or none.
  defp unsettled(instance) do
    with {:ok, sessions} <- listed(namespace(), "ehossession", @session_columns),
         {:ok, roles} <- listed(@data, "databaserole", @role_columns) do
      unsettled_roles(roles, instance) ++
        Enum.flat_map(sessions, &session_row(&1, roles))
    else
      {:error, reason} -> [{:unread, reason}]
    end
  end

  # A row that does not split into its columns, as a message with a line break leaves, holds the
  # wait and is said, rather than counted settled.
  defp unsettled_roles(roles, instance) do
    roles
    |> Enum.map(&role_row(&1, instance))
    |> Enum.reject(&is_nil/1)
  end

  defp role_row(
         [name, instance, deleting, session, applied, observed, generation, message],
         instance
       ) do
    case role_unsettled(deleting, session, applied == "true" and observed == generation) do
      nil -> nil
      reason -> {reason, name, deleting, applied, observed, generation, message}
    end
  end

  defp role_row(
         [_name, _cluster, _deleting, _session, _applied, _observed, _generation, _message],
         _instance
       ),
       do: nil

  defp role_row(other, _instance), do: {:unparsed, Enum.join(other, " ")}

  # A session's role has the session's name; one the operator has not written yet holds the wait.
  defp session_row([name, "<none>"], roles) do
    if Enum.any?(roles, &match?([^name | _], &1)), do: [], else: [{:role_missing, name}]
  end

  defp session_row([name, _ending], _roles), do: [{:session_ending, name}]
  defp session_row(other, _roles), do: [{:unparsed, Enum.join(other, " ")}]

  defp role_unsettled(deleting, _session, _applied) when deleting != "<none>", do: :deleting
  defp role_unsettled(_deleting, "<none>", _applied), do: nil
  defp role_unsettled(_deleting, _session, false), do: :not_applied
  defp role_unsettled(_deleting, _session, true), do: nil

  # Each row's columns, split on runs of spaces: every column but the last is a name, a time, a
  # number or `<none>`, so the last, CloudNativePG's message, keeps its own spaces.
  defp listed(ns, resource, columns) do
    args =
      ["-n", ns, "get", resource, "--request-timeout=10s", "-o", "custom-columns=" <> columns] ++
        ["--no-headers"]

    case kubectl_stdout(args) do
      {stdout, _stderr, 0} ->
        count = columns |> String.split(",") |> length()

        {:ok,
         for(
           line <- String.split(stdout, "\n", trim: true),
           do: String.split(line, ~r/\s+/, parts: count)
         )}

      {_stdout, stderr, status} ->
        {:error, "kubectl get #{resource} exited #{status}: #{last_line(stderr)}"}
    end
  end

  defp admits?(instance_pod, ip) do
    case kubectl([
           "-n",
           @data,
           "exec",
           instance_pod,
           "-c",
           "postgres",
           "--",
           "psql",
           "-d",
           "apps",
           "-tAc",
           "SELECT count(*) FROM pg_hba_file_rules WHERE address = #{sql_literal(ip)}"
         ]) do
      {output, 0} -> last_line(output) != "0"
      _failed -> false
    end
  end

  @doc "`value` as an SQL string literal, for psql: quoted, with its quotes doubled."
  @spec sql_literal(String.t()) :: String.t()
  def sql_literal(value), do: "'" <> String.replace(value, "'", "''") <> "'"

  @doc """
  Removes, as PostgreSQL's own superuser and with `kubectl`, what the operator keeps on purpose
  for a binding to the chart's instance `instance`, `shared` unless named (D-54): the schema `schema`, its two roles and its
  two groups (D-171), their entries in CloudNativePG's objects, which it would otherwise keep
  failing on without the roles, holding the `apps` `Database`'s status back, and the roles'
  passwords in `ehos-data`.
  """
  @spec drop_binding_data(String.t(), String.t()) :: :ok
  def drop_binding_data(schema, instance \\ "shared") do
    data = @data

    # Each is best effort: what is already gone is left as it is.
    _dropped =
      for sql <- [
            "DROP SCHEMA IF EXISTS #{schema} CASCADE",
            # The owner's default privilege in every schema (D-116), which the schema leaves.
            "DROP OWNED BY #{schema}_owner",
            "DROP ROLE IF EXISTS #{schema}_app",
            # Its groups (D-171), once nothing is granted them: the schema took that with it.
            "DROP ROLE IF EXISTS #{schema}_read",
            "DROP ROLE IF EXISTS #{schema}_write",
            "DROP ROLE IF EXISTS #{schema}_owner"
          ] do
        kubectl([
          "-n",
          data,
          "exec",
          "#{instance}-1",
          "-c",
          "postgres",
          "--",
          "psql",
          "-d",
          "apps",
          "-c",
          sql
        ])
      end

    _patched =
      with {output, 0} <-
             kubectl(["-n", data, "get", "database", "#{instance}-apps", "-o", "json"]),
           {start, _length} <- :binary.match(output, "{") do
        database = output |> binary_part(start, byte_size(output) - start) |> Jason.decode!()
        schemas = Enum.reject(database["spec"]["schemas"] || [], &(&1["name"] == schema))

        kubectl([
          "-n",
          data,
          "patch",
          "database",
          "#{instance}-apps",
          "--type=merge",
          "-p",
          Jason.encode!(%{"spec" => %{"schemas" => schemas}})
        ])
      end

    dashed = String.replace(schema, "_", "-")

    _deleted =
      kubectl([
        "-n",
        data,
        "delete",
        "databaserole",
        "#{dashed}-owner",
        "#{dashed}-app",
        "#{dashed}-read",
        "#{dashed}-write",
        "--wait=false"
      ])

    _deleted =
      kubectl([
        "-n",
        data,
        "delete",
        "secret",
        "ehos-role-#{dashed}-owner",
        "ehos-role-#{dashed}-app"
      ])

    :ok
  end

  @doc """
  Forwards a free local port to `target`'s `remote_port` in `ns` (`service/ledger`, for one), calls
  `fun` with the local port, and stops the forward. A port forward reaches the pod from inside its
  own network namespace, so the pod's network rules do not stand in the way: a test of those rules
  uses `probe/5`.
  """
  @spec with_port_forward(String.t(), String.t(), pos_integer(), (pos_integer() -> result)) ::
          result
        when result: term()
  def with_port_forward(ns, target, remote_port, fun) do
    {forward, local_port} = port_forward(ns, target, remote_port)

    try do
      fun.(local_port)
    after
      stop_port_forward(forward)
    end
  end

  @doc """
  Forwards a free local port, or `local_port`, to `target`'s `remote_port` in `ns` until
  `stop_port_forward/1`, for a forward that outlives one call. Answers the forward, its kubectl
  port and process id, and the local port. The calling process owns the port and gets `{port, {:exit_status, status}}` when
  kubectl exits; once that process has exited, only `stop_port_forward/1` ends kubectl, by its
  process id.
  """
  @spec port_forward(String.t(), String.t(), pos_integer(), non_neg_integer()) ::
          {{port(), non_neg_integer()}, pos_integer()}
  def port_forward(ns, target, remote_port, local_port \\ 0) do
    local = if local_port == 0, do: "", else: Integer.to_string(local_port)

    kubectl = System.find_executable("kubectl")

    port =
      Port.open({:spawn_executable, kubectl}, [
        :binary,
        :exit_status,
        :stderr_to_stdout,
        args: [
          "--context",
          Cluster.context(cluster()),
          "-n",
          ns,
          "port-forward",
          target,
          "#{local}:#{remote_port}"
        ]
      ])

    {:os_pid, os_pid} = Port.info(port, :os_pid)

    try do
      {{port, os_pid}, forwarded_port(port, "")}
    rescue
      # A forward that did not start is ended here, or kubectl outlives the test; one whose kubectl
      # exited is not, since its process id may be another process's by now.
      error ->
        if Port.info(port), do: stop_port_forward({port, os_pid})
        reraise error, __STACKTRACE__
    end
  end

  @doc "Stops a forward `port_forward/4` started, by kubectl's process id."
  @spec stop_port_forward({port(), non_neg_integer()}) :: :ok
  def stop_port_forward({_port, os_pid}) do
    _ = System.cmd("kill", [Integer.to_string(os_pid)], stderr_to_stdout: true)
    :ok
  end

  defp forwarded_port(port, seen) do
    receive do
      {^port, {:data, data}} ->
        seen = seen <> data

        case Regex.run(~r/Forwarding from 127\.0\.0\.1:(\d+)/, seen, capture: :all_but_first) do
          [number] -> String.to_integer(number)
          nil -> forwarded_port(port, seen)
        end

      {^port, {:exit_status, status}} ->
        ExUnit.Assertions.flunk("kubectl port-forward exited #{status}:\n#{seen}")
    after
      30_000 -> ExUnit.Assertions.flunk("kubectl port-forward did not start:\n#{seen}")
    end
  end

  @doc """
  The account the ReplicaSet controller makes pods as, which a test impersonates to make a pod with
  an application's labels in an environment, as its Deployment would (#454).
  """
  @spec replicaset_controller() :: String.t()
  def replicaset_controller, do: "system:serviceaccount:kube-system:replicaset-controller"

  @doc """
  The address of a running pod in `namespace` that the label selector `selector` matches, waiting
  up to 90 s for one; fails the test with kubectl's last answer otherwise.

  The address is read from kubectl's stdout alone and from a pod that is running and not being
  deleted: a notice kubectl writes to stderr, a pod not scheduled yet or one terminating after a
  rollout would give no address, or the wrong one (#1349). A missing address would make every
  refusal a test checks against it pass.
  """
  @spec pod_ip!(String.t(), String.t()) :: String.t()
  def pod_ip!(namespace, selector) do
    running_pod_ip!(["-n", namespace, "get", "pods", "-l", selector, "-o", "json"])
  end

  @doc "The address of the pod `pod` in `namespace`, as `pod_ip!/2` reads it."
  @spec named_pod_ip!(String.t(), String.t()) :: String.t()
  def named_pod_ip!(namespace, pod) do
    running_pod_ip!(["-n", namespace, "get", "pod", pod, "-o", "json"])
  end

  # Longer than the 60 attempts, a second apart, that the wait made before (#1349): a CNPG primary
  # after a restart, or a pod on a fresh CI node, can take that long. Two waits and their last
  # kubectl calls, bounded by `--request-timeout`, fit in the shortest timeout of a module that
  # calls this, three minutes, so the test fails with kubectl's answer.
  @pod_ip_wait :timer.seconds(90)

  defp running_pod_ip!(args) do
    wait_for_pod_ip(
      args ++ ["--request-timeout=10s"],
      System.monotonic_time(:millisecond) + @pod_ip_wait
    )
  end

  defp wait_for_pod_ip(args, deadline) do
    answer = kubectl_stdout(args)

    case running_ip(answer) do
      nil -> wait_again(args, deadline, answer)
      ip -> ip
    end
  end

  defp wait_again(args, deadline, answer) do
    if System.monotonic_time(:millisecond) < deadline do
      Process.sleep(1_000)
      wait_for_pod_ip(args, deadline)
    else
      ExUnit.Assertions.flunk(no_running_pod(args, answer))
    end
  end

  @doc false
  # What `pod_ip!/2` fails with: each pod's name, phase, address and deletion, never kubectl's whole
  # answer, whose specs may carry a credential to CI's log. Public for its test only.
  @spec no_running_pod([String.t()], {String.t(), String.t(), non_neg_integer()}) :: String.t()
  def no_running_pod(args, {stdout, stderr, status}) do
    """
    no running pod with an address within #{div(@pod_ip_wait, 1_000)} s: kubectl #{Enum.join(args, " ")} exited #{status}
    pods:
    #{pods(stdout, status)}
    stderr:
    #{stderr}\
    """
  end

  defp pods(stdout, 0) do
    case Jason.decode(stdout) do
      {:ok, answer} -> answer |> Map.get("items", [answer]) |> pod_lines()
      {:error, _error} -> "(not JSON, #{byte_size(stdout)} bytes)"
    end
  end

  defp pods(_stdout, _status), do: "(none)"

  defp pod_lines([]), do: "(none)"
  defp pod_lines(pods), do: Enum.map_join(pods, "\n", &pod/1)

  defp pod(pod) do
    "#{get_in(pod, ["metadata", "name"])}: phase #{inspect(get_in(pod, ["status", "phase"]))}, " <>
      "address #{inspect(get_in(pod, ["status", "podIP"]))}, " <>
      "deleting since #{inspect(get_in(pod, ["metadata", "deletionTimestamp"]))}"
  end

  @doc false
  # The address `pod_ip!/2` takes from kubectl's `answer`, or `nil` to ask again: an answer that is
  # not JSON is asked again too, so the wait ends with `no_running_pod/2`. Public for its test only.
  @spec running_ip({String.t(), String.t(), non_neg_integer()}) :: String.t() | nil
  def running_ip({stdout, _stderr, 0}) do
    case Jason.decode(stdout) do
      {:ok, answer} -> answer |> Map.get("items", [answer]) |> Enum.find_value(&running_address/1)
      {:error, _error} -> nil
    end
  end

  def running_ip({_stdout, _stderr, _status}), do: nil

  defp running_address(pod) do
    ip = get_in(pod, ["status", "podIP"])

    if pod["status"]["phase"] == "Running" and is_nil(pod["metadata"]["deletionTimestamp"]) and
         is_binary(ip) and ip =~ ~r/^\d+\.\d+\.\d+\.\d+$/,
       do: ip
  end

  @doc """
  Prints to the job's log who holds the connections of the chart's instance `instance` when
  `result`, a `{output, status}` from `psql`, is PostgreSQL's refusal for want of an unreserved
  slot, and returns `result` as it is. The report is `instance_connections/1`'s.
  """
  @spec report_full_instance({String.t(), integer()}, String.t()) :: {String.t(), integer()}
  def report_full_instance({output, _status} = result, instance) do
    if output =~ "remaining connection slots are reserved",
      do:
        IO.puts(
          "\n#{instance}'s connections when it refused one:\n#{instance_connections(instance)}"
        )

    result
  end

  @doc """
  Who holds the connections of the chart's instance `instance`, read as its superuser, who still
  has slots of its own: its connection settings, its client backends counted by role, application
  and state (`true` where the role may take a reserved slot), and each one with its start and
  address, fields split by `|`. The superuser's own connection is left out; a read that fails says
  so first.
  """
  @spec instance_connections(String.t()) :: String.t()
  def instance_connections(instance) do
    clients =
      "FROM pg_stat_activity WHERE backend_type = 'client backend' AND pid <> pg_backend_pid()"

    queries = [
      "SELECT 'settings: max_connections=' || current_setting('max_connections') || " <>
        "' superuser_reserved_connections=' || current_setting('superuser_reserved_connections') || " <>
        "' reserved_connections=' || current_setting('reserved_connections')",
      "SELECT 'by role: count|role|application|state|may take a reserved slot'",
      "SELECT concat_ws('|', count(*), coalesce(usename, '-'), " <>
        "coalesce(nullif(application_name, ''), '-'), coalesce(state, '-'), " <>
        "coalesce(pg_has_role(usename, 'pg_use_reserved_connections', 'USAGE')::text, '-')) " <>
        "#{clients} GROUP BY usename, application_name, state ORDER BY count(*) DESC",
      "SELECT 'each: role|application|state|started|address'",
      "SELECT concat_ws('|', coalesce(usename, '-'), coalesce(nullif(application_name, ''), '-'), " <>
        "coalesce(state, '-'), backend_start, coalesce(client_addr::text, 'local')) " <>
        "#{clients} ORDER BY backend_start"
    ]

    # Bounded as the filler's count is, so a stalled instance holds no superuser slot for long.
    psql =
      ["env", "PGCONNECT_TIMEOUT=5", "PGOPTIONS=-c statement_timeout=5000", "psql", "-d", "apps"] ++
        ["-tA", "-v", "ON_ERROR_STOP=1"] ++ Enum.flat_map(queries, &["-c", &1])

    case kubectl(["-n", @data, "exec", "#{instance}-1", "-c", "postgres", "--" | psql]) do
      {output, 0} -> output
      {output, status} -> "(the read failed, status #{status})\n" <> output
    end
  end

  @doc """
  The last line of `output`; empty when none.

  In `kubectl!/1`'s output it comes after kubectl's own warnings, which kubectl writes first. What
  a command run with `kubectl exec` writes to stderr may come after it, so read that command's
  answer from `kubectl_stdout!/1`.
  """
  @spec last_line(String.t()) :: String.t()
  def last_line(output), do: output |> String.split("\n", trim: true) |> List.last("")
end
