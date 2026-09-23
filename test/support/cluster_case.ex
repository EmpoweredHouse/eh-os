defmodule Ehos.ClusterCase do
  @moduledoc """
  Tests that run against the local cluster `mix ehos.cluster up` creates, with EHOS installed from
  its chart. They are tagged `:cluster`, excluded by default, and run with
  `mix test --only cluster` (CI's `Cluster` job does so after `mix ehos.cluster up`).

  They talk to the cluster through `kubectl`, always naming its context, so they never touch
  another cluster. Authorization is tested with real requests made as a service account
  (`--as`) and `--dry-run=server`: the API server authorizes and validates them in full, and
  nothing is created.
  """

  use ExUnit.CaseTemplate
  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  alias Ehos.Dev.Cluster

  using do
    quote do
      import Ehos.ClusterCase

      @moduletag :cluster
    end
  end

  @doc "The cluster the tests run against, as `deploy/k3d/ehos.yaml` describes it."
  @spec cluster() :: Cluster.t()
  def cluster, do: Cluster.parse_config(File.read!("deploy/k3d/ehos.yaml"))

  @doc "The namespace EHOS is installed in."
  @spec namespace() :: String.t()
  def namespace, do: Ehos.Cluster.namespace()

  @doc "The Kubernetes user a service account of the EHOS release acts as."
  @spec service_account(String.t()) :: String.t()
  def service_account(component), do: "system:serviceaccount:#{namespace()}:ehos-#{component}"

  @doc """
  Runs `kubectl` against the cluster with `args`, returning its combined output and exit status.
  """
  @spec kubectl([String.t()]) :: {String.t(), non_neg_integer()}
  def kubectl(args) do
    System.cmd("kubectl", ["--context", "k3d-" <> cluster().name | args], stderr_to_stdout: true)
  end

  @doc "Runs `kubectl` and returns its output, failing the test when it fails."
  @spec kubectl!([String.t()]) :: String.t()
  def kubectl!(args) do
    case kubectl(args) do
      {output, 0} ->
        output

      {output, status} ->
        ExUnit.Assertions.flunk("kubectl #{Enum.join(args, " ")} exited #{status}:\n#{output}")
    end
  end

  @doc """
  Asks the API server to create `manifest` in `namespace` as `user`, without creating it.

  Returns `:allowed`, `{:forbidden, message}`, or `{:error, output}` for any other failure.
  """
  @spec create_as(String.t(), String.t(), map(), Path.t()) ::
          :allowed | {:forbidden, String.t()} | {:error, String.t()}
  def create_as(user, namespace, manifest, dir) do
    path = Path.join(dir, "manifest-#{System.unique_integer([:positive])}.json")
    File.write!(path, Jason.encode!(manifest))

    kubectl(["--as", user, "-n", namespace, "create", "--dry-run=server", "-f", path])
    |> authorization()
  end

  @doc """
  Asks whether `user` may `verb` `resource` in `namespace`, as the API server decides it.

  A subresource is named with `subresource:`. Written as `resource/status`, kubectl would read
  `status` as the name of an object instead.
  """
  @spec can_i?(String.t(), String.t(), String.t(), String.t(), keyword()) :: boolean()
  def can_i?(user, verb, resource, namespace, opts \\ []) do
    subresource = for s <- List.wrap(opts[:subresource]), do: "--subresource=" <> s

    match?(
      {"yes" <> _, 0},
      kubectl(["auth", "can-i", verb, resource, "--as", user, "-n", namespace | subresource])
    )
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

  @doc "A GET through the cluster's ingress, with the console's host name."
  @spec get(String.t()) :: Req.Response.t()
  def get(path) do
    Req.get!("http://127.0.0.1:#{cluster().http_port}#{path}",
      headers: [host: "ehos.localhost"],
      retry: false,
      receive_timeout: 5_000
    )
  end

  defp authorization({_output, 0}), do: :allowed

  defp authorization({output, _status}) do
    if output =~ "is forbidden", do: {:forbidden, output}, else: {:error, output}
  end
end
