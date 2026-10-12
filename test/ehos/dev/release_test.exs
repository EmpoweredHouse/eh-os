defmodule Ehos.Dev.ReleaseTest do
  use ExUnit.Case, async: true

  alias Ehos.Dev.Release

  @image "ghcr.io/empoweredhouse/ehos@sha256:" <> String.duplicate("6", 64)
  @chart "oci://ghcr.io/empoweredhouse/charts/ehos@sha256:" <> String.duplicate("c", 64)

  @release_json %{
    "schema" => "ehos.release/v1",
    "component" => "ehos",
    "version" => "0.6.0",
    "image" => @image,
    "chart" => @chart,
    "migrates" => false
  }

  # GitHub's API: the release, by tag or as the newest, and its release.json as an asset.
  defp github(release_json \\ @release_json, tag \\ "v0.6.0", asset \\ %{}) do
    test = self()

    Req.Test.stub(__MODULE__, fn conn ->
      send(test, {:asked, conn.request_path, Plug.Conn.get_req_header(conn, "authorization")})
      answer(conn, release_json, tag, asset)
    end)
  end

  defp answer(%{request_path: "/repos/EmpoweredHouse/eh-os/releases/assets/7"} = conn, json, _, _) do
    body = if is_binary(json), do: json, else: Jason.encode!(json)
    Plug.Conn.send_resp(conn, 200, body)
  end

  defp answer(%{request_path: path} = conn, _json, tag, asset) do
    if path in [
         "/repos/EmpoweredHouse/eh-os/releases/latest",
         "/repos/EmpoweredHouse/eh-os/releases/tags/#{tag}"
       ],
       do:
         Req.Test.json(conn, %{
           "tag_name" => tag,
           "assets" => [
             %{"name" => "ehos-modules.tar.gz", "url" => "https://api.github.com/x/1"},
             Map.merge(
               %{
                 "name" => "release.json",
                 "size" => 800,
                 "url" => "https://api.github.com/repos/EmpoweredHouse/eh-os/releases/assets/7"
               },
               asset
             )
           ]
         }),
       else: Plug.Conn.send_resp(conn, 404, ~s({"message":"Not Found"}))
  end

  defp find(version),
    do: Release.find(version, "a-token", req_options: [plug: {Req.Test, __MODULE__}])

  test "reads the newest release's image and chart by digest, with the token" do
    github()

    assert find("newest") ==
             {:ok,
              %{
                version: "0.6.0",
                image: @image,
                chart: @chart,
                digest: "sha256:" <> String.duplicate("6", 64)
              }}

    assert_received {:asked, "/repos/EmpoweredHouse/eh-os/releases/latest", ["Bearer a-token"]}
    assert_received {:asked, "/repos/EmpoweredHouse/eh-os/releases/assets/7", ["Bearer a-token"]}
  end

  test "reads the release a version names" do
    github()
    assert {:ok, %{version: "0.6.0"}} = find("0.6.0")
    assert_received {:asked, "/repos/EmpoweredHouse/eh-os/releases/tags/v0.6.0", _token}

    assert {:error, message} = find("0.4.0")
    assert message =~ "GitHub answered 404"
  end

  test "refuses a version that is none, before asking GitHub" do
    assert find("latest; rm") ==
             {:error, "--from-release takes a version, such as 0.6.0, or newest"}

    refute_received {:asked, _path, _token}
  end

  test "refuses a release.json that names no image and chart of EmpoweredHouse's by digest, or another version" do
    for json <- [
          %{@release_json | "image" => "ghcr.io/empoweredhouse/ehos:latest"},
          %{
            @release_json
            | "chart" => "oci://elsewhere.example/ehos@sha256:" <> String.duplicate("c", 64)
          },
          %{@release_json | "version" => "0.5.0"},
          Map.delete(@release_json, "schema"),
          "not json"
        ] do
      github(json)
      assert {:error, message} = find("newest")

      assert message =~
               "The release.json of EHOS's release v0.6.0 names no version, image and chart"
    end
  end

  test "sends the token for an asset to GitHub's API alone, and asks for none far too large" do
    github(@release_json, "v0.6.0", %{"url" => "https://elsewhere.example/assets/7"})

    assert find("newest") ==
             {:error, "EHOS's release names its release.json at an unexpected address"}

    refute_received {:asked, "/assets/7", _token}

    github(@release_json, "v0.6.0", %{"size" => 10_000_000})
    assert {:error, message} = find("newest")
    assert message =~ "is not one: 10000000 bytes"
    refute_received {:asked, "/repos/EmpoweredHouse/eh-os/releases/assets/7", _token}
  end
end
