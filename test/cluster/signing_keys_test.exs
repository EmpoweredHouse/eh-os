defmodule Ehos.Cluster.SigningKeysTest do
  # D-33: the chart's key signs, the JWKS publishes it, and only the governance plane's server
  # holds it.
  use Ehos.ClusterCase, async: true

  @moduletag evidence: "D-33"

  defp secret_kids do
    secret =
      kubectl!(["-n", namespace(), "get", "secret", "ehos-governance-signing-keys", "-o", "json"])
      |> Jason.decode!()

    for file <- ["current.pem", "previous.pem"],
        encoded = secret["data"][file],
        do: encoded |> Base.decode64!() |> JOSE.JWK.from_pem() |> JOSE.JWK.thumbprint()
  end

  test "the JWKS, through the ingress, publishes the keys of the chart's secret, current first" do
    response = get("/.well-known/jwks.json")

    assert response.status == 200
    assert Enum.map(response.body["keys"], & &1["kid"]) == secret_kids()
    refute Enum.any?(response.body["keys"], &Map.has_key?(&1, "d"))
  end

  test "only the governance plane's server mounts the signing keys" do
    deployments =
      kubectl!(["-n", namespace(), "get", "deployments", "-o", "json"]) |> Jason.decode!()

    mounting =
      for deployment <- deployments["items"],
          spec = deployment["spec"]["template"]["spec"],
          container <- (spec["initContainers"] || []) ++ spec["containers"],
          mount <- container["volumeMounts"] || [],
          volume = Enum.find(spec["volumes"] || [], &(&1["name"] == mount["name"])),
          get_in(volume, ["secret", "secretName"]) == "ehos-governance-signing-keys",
          do: {deployment["metadata"]["name"], container["name"], mount["readOnly"]}

    assert mounting == [{"ehos-governance", "governance", true}]
  end
end
