defmodule Ehos.Cluster.RecipientReadsTest do
  # D-EI: a recipient of the role `ei`, whose rows the test's script writes since the image takes no
  # license of a test, gets an access token at EHOS's token endpoint with its key, and reads the
  # catalog through the role at `https://ei.<host>/`, which `mix ehos.cluster up` and `deploy` turn
  # on. Removing its key stops the token it already holds at the next read.
  #
  # Each test adds a recipient of its own and removes it, so the order ExUnit runs them in does not
  # matter.
  use Ehos.ClusterCase, async: false

  alias Ehos.ClusterEi

  @moduletag timeout: :timer.minutes(10)

  setup_all do
    # The role and its address answer once the chart's Deployment and Ingress are ready. A run
    # that times out names the last answer the address gave, the role's Deployment's conditions
    # and its pods' last lines.
    last =
      Enum.reduce_while(1..180, nil, fn attempt, _last ->
        if attempt > 1, do: Process.sleep(1_000)

        case ClusterEi.get(nil, "/openapi.json") do
          %Req.Response{status: 200} -> {:halt, :ready}
          %Req.Response{status: status, body: body} -> {:cont, {status, error(body)}}
        end
      end)

    if last != :ready, do: flunk(not_ready(last))

    :ok
  end

  setup do
    key_file = ClusterEi.add_recipient!("cluster-ei-#{System.unique_integer([:positive])}")
    on_exit(fn -> ClusterEi.remove_recipient!(key_file) end)
    %{key_file: key_file}
  end

  @tag evidence: "D-EI"
  test "a recipient reads the catalog with a credential got with the key of its key file", %{
    key_file: key_file
  } do
    # A failed match prints its right side, and the key file holds a private key: compare a copy
    # without it.
    assert Map.take(key_file, ["format", "roleAddress"]) == %{
             "format" => "ehos.ei_key/v1",
             "roleAddress" => "https://#{ClusterEi.host()}/"
           }

    token = ClusterEi.token!(key_file)

    assert %Req.Response{status: 200, body: catalog} = ClusterEi.get(token, "/v1/catalog")
    assert catalog["recipient"]["id"] == key_file["recipient"]["id"]
    assert catalog["recipient"]["pseudonymGeneration"] == 1
    assert is_list(catalog["applications"])

    # No application that the cluster tests deploy carries an export document, so every export is
    # `none`.
    for application <- catalog["applications"], environment <- application["environments"] do
      assert environment["export"] == %{"state" => "none", "reasons" => []}
    end
  end

  test "the role refuses a request with no credential, and names no error in its challenge" do
    assert %Req.Response{status: 401, body: %{"error" => "invalid_token"}} =
             response = ClusterEi.get(nil, "/v1/catalog")

    assert Req.Response.get_header(response, "www-authenticate") == [~s(Bearer realm="ehos")]
  end

  test "the token endpoint takes the role's address as resource, and refuses any other", %{
    key_file: key_file
  } do
    {status, body} = ClusterEi.token(key_file, %{"resource" => key_file["roleAddress"]})
    assert {status, is_binary(body["access_token"])} == {200, true}

    without_slash = String.trim_trailing(key_file["roleAddress"], "/")

    # The status and the error alone, so a token the endpoint should not have given is not printed.
    {status, body} = ClusterEi.token(key_file, %{"resource" => without_slash})
    assert {status, body["error"]} == {400, "invalid_target"}
  end

  test "a removed key is refused at the token endpoint, and its token at the next read", %{
    key_file: key_file
  } do
    token = ClusterEi.token!(key_file)
    assert %Req.Response{status: 200} = ClusterEi.get(token, "/v1/catalog")

    %{"removed" => true} = ClusterEi.remove_key!(key_file)

    assert %Req.Response{status: 401, body: %{"error" => "invalid_token"}} =
             response = ClusterEi.get(token, "/v1/catalog")

    assert Req.Response.get_header(response, "www-authenticate") == [
             ~s(Bearer realm="ehos", error="invalid_token")
           ]

    {status, body} = ClusterEi.token(key_file)
    assert {status, body["error"]} == {401, "invalid_client"}
  end

  defp error(%{"error" => error}), do: error
  defp error(_body), do: "no error"

  defp not_ready({status, error}) do
    role = ["--namespace", namespace(), "--selector", "app.kubernetes.io/component=ei"]

    conditions =
      stdout(
        ["get", "deployment" | role] ++ ["--output", "jsonpath={.items[*].status.conditions}"]
      )

    logs = stdout(["logs" | role] ++ ["--all-containers", "--tail=40"])

    redacted("""
    #{ClusterEi.host()} answered #{status} #{error}, not 200, for 180 s.
    The role's Deployment's conditions: #{conditions}
    Its pods' last 40 lines:
    #{logs}
    """)
  end

  defp stdout(args) do
    case kubectl_stdout(args) do
      {out, _err, 0} -> out
      {_out, err, status} -> "kubectl exited #{status}: #{err}"
    end
  end
end
