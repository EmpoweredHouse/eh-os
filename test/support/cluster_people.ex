defmodule Ehos.ClusterPeople do
  @moduledoc """
  What the cluster tests of the people directory share: ehos-ledger's image deployed to an
  environment of its own with a manifest that asks for the people (D-81, D-259), the workload's
  client key, which the operator made, and what a people manager and an administrator decide there,
  through test/support/cluster/people_directory.exs. test/cluster/people_directory_test.exs and
  people_client_test.exs use it.

  Nothing here prints a key, a sign-in link or a person's name: a failure message reaches CI's log.
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  import Ehos.ClusterCase
  import ExUnit.Assertions, only: [flunk: 1]

  @script "test/support/cluster/people_directory.exs"
  @marker "PEOPLE_DIRECTORY"
  @image Ehos.FirstDeployment.image()

  @typedoc "Ledger deployed in one environment: its ids there, and its workload's client."
  @type ledger :: %{
          deployment: map(),
          application_id: String.t(),
          environment_id: String.t(),
          environment: String.t(),
          client_id: String.t(),
          key: map()
        }

  @doc """
  Deploys ledger to `environment`, asking for the people as `people` says, `"read"` or a map of
  parts, and waits until it is active and the operator has made its workload's key. An agreement
  that an earlier run left there is withdrawn. Call it from `setup_all`.
  """
  @spec deploy!(String.t(), String.t() | map()) :: ledger()
  def deploy!(environment, people) do
    require_pull_credential!(@image)
    namespace = "ehos-env-#{environment}"

    context =
      case eval!("deploy", environment: environment, image: @image, manifest: manifest(people)) do
        %{"deployment" => d, "application_id" => a, "environment_id" => e} ->
          %{deployment: d, application_id: a, environment_id: e}

        other ->
          flunk("#{@script} printed #{inspect(Map.keys(other))}")
      end

    _withdrawn = decide("withdraw", context)

    # The installation's credential, copied into the environment, which the kubelet pulls with.
    await("the pull credential was not copied into #{namespace}", 60, fn ->
      match?({_output, 0}, kubectl(["-n", namespace, "get", "secret", "ehos-pull"]))
    end)

    await_deployment(context.deployment, "active", 600)

    Map.merge(context, %{
      environment: environment,
      client_id: "ledger/#{environment}",
      key: workload_key!(namespace)
    })
  end

  @doc "Runs `action` of the script for `ledger`, there, with what else it needs in `given`."
  @spec decide(String.t(), map(), keyword()) :: map()
  def decide(action, ledger, given \\ []) do
    eval!(
      action,
      [application_id: ledger.application_id, environment_id: ledger.environment_id] ++ given
    )
  end

  @doc "Runs `action` of the script with `given`."
  @spec eval!(String.t(), keyword()) :: map()
  def eval!(action, given), do: governance_eval!(@script, @marker, [action: action] ++ given)

  # Ledger's v2 manifest raised to the oldest one that can ask so, as
  # test/ehos_web/workload_people_api_test.exs and workload_own_people_api_test.exs raise it.
  defp manifest(people) do
    {schema, ehos_yaml} =
      if people == "read",
        do: {"ehos.manifest/v3", "ehos.yaml/v3"},
        else: {"ehos.manifest/v11", "ehos.yaml/v9"}

    Ehos.FirstDeployment.manifest()
    |> File.read!()
    |> Jason.decode!()
    |> Map.merge(%{"schema" => schema, "ehos_yaml" => ehos_yaml})
    |> put_in(["needs", "people"], people)
    |> Jason.encode!()
  end

  # The private key the operator made for the workload, in the Secret it mounts (D-81).
  defp workload_key!(namespace) do
    await("the operator made no key for ledger in #{namespace}", 60, fn ->
      kubectl([
        "-n",
        namespace,
        "get",
        "secret",
        "ehos-sign-in-key-ledger",
        "-o",
        "jsonpath={.data.client\\.jwk}"
      ])
      |> decoded_key()
    end)
  end

  # Never `decode!`: its error would quote the key.
  defp decoded_key({output, 0}) do
    with {:ok, json} <- output |> last_line() |> Base.decode64(),
         {:ok, key} <- Jason.decode(json) do
      key
    else
      _undecoded -> nil
    end
  end

  defp decoded_key(_missing), do: nil
end
