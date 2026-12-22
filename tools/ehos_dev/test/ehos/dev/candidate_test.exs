defmodule Ehos.Dev.CandidateTest do
  # D-EI: a candidate deployed through EHOS's API from a bundle directory and an export document,
  # each file checked against bundle.json, with a credential of the administrator. kubectl is
  # CommandRunnerMock's, EHOS Req.Test's.
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.Dev.Candidate
  alias Ehos.Dev.CommandRunnerMock

  @moduletag :tmp_dir
  @moduletag evidence: "D-EI"

  @config """
  metadata: {name: ehos}
  ports: [{port: "127.0.0.1:443:443", nodeFilters: [loadbalancer]}]
  registries: {create: {name: k3d-ehos-registry.localhost, hostPort: "5111"}}
  """
  @image "k3d-ehos-registry.localhost:5111/orders@sha256:" <> String.duplicate("a", 64)
  @manifest ~s({"application":"orders"})
  @graph [~s({"graph":"domain"}), ~s({"graph":"contract"})]
  @assistant ~s({"assistant":true})
  @export ~s({"schema":"ehos.ei_export/v1"})

  setup :verify_on_exit!

  setup %{tmp_dir: dir} do
    bundle = Path.join(dir, "bundle")
    File.mkdir_p!(Path.join(bundle, "graph"))
    File.write!(Path.join(bundle, "ehos.manifest.json"), @manifest)
    File.write!(Path.join(bundle, "ehos.assistant.json"), @assistant)

    for {graph, n} <- Enum.with_index(@graph),
        do: File.write!(Path.join(bundle, "graph/#{n}.json"), graph)

    export = Path.join(dir, "ei_export.json")
    File.write!(export, @export)

    index = %{
      "schema" => "ehos.bundle/v3",
      "manifest" => file("ehos.manifest.json", @manifest),
      "graph" => for({graph, n} <- Enum.with_index(@graph), do: file("graph/#{n}.json", graph)),
      "assistant" => file("ehos.assistant.json", @assistant)
    }

    write_index(bundle, index)
    %{bundle: bundle, export: export, index: index}
  end

  defp file(path, bytes),
    do: %{
      "path" => path,
      "bytes" => byte_size(bytes),
      "sha256" => :sha256 |> :crypto.hash(bytes) |> Base.encode16(case: :lower)
    }

  defp write_index(bundle, index),
    do: File.write!(Path.join(bundle, "bundle.json"), Jason.encode!(index))

  defp deploy(c, opts \\ []) do
    Candidate.deploy(
      [
        bundle: c.bundle,
        ei_export: c.export,
        image: @image,
        environment: "staging",
        config: @config,
        runner: CommandRunnerMock,
        plug: {Req.Test, __MODULE__}
      ] ++ opts
    )
  end

  test "sends the bundle's parts in its order, then the export document", c do
    assert Candidate.parts(c.bundle, c.export) ==
             {:ok,
              [
                {"manifest", @manifest},
                {"graph", Enum.at(@graph, 0)},
                {"graph", Enum.at(@graph, 1)},
                {"assistant", @assistant},
                {"ei_export", @export}
              ]}

    assert {:ok, [{"manifest", @manifest}, _graph, _other, {"assistant", @assistant}]} =
             Candidate.parts(c.bundle, nil)
  end

  test "takes the export document a v4 index names, and refuses a second one beside it", c do
    File.write!(Path.join(c.bundle, "ei_export.json"), @export)

    write_index(
      c.bundle,
      Map.merge(c.index, %{
        "schema" => "ehos.bundle/v4",
        "ei_export" => file("ei_export.json", @export)
      })
    )

    assert {:ok, parts} = Candidate.parts(c.bundle, nil)
    assert List.last(parts) == {"ei_export", @export}

    assert Candidate.parts(c.bundle, c.export) ==
             {:error, "bundle.json names an export document: leave out --ei-export"}
  end

  test "refuses a file that is not the one bundle.json names", c do
    File.write!(Path.join(c.bundle, "ehos.assistant.json"), "{}")

    assert {:error,
            "ehos.assistant.json is not the file bundle.json names: it holds 2 bytes" <> _} =
             Candidate.parts(c.bundle, c.export)
  end

  test "refuses a path no version of bundle.json allows, before it reads it", c do
    write_index(c.bundle, %{c.index | "graph" => [file("../ei_export.json", @export)]})

    assert Candidate.parts(c.bundle, c.export) ==
             {:error,
              ~s(bundle.json names "../ei_export.json" for graph, a path no version allows)}
  end

  test "refuses an index of a version it does not know, and a utility service's", c do
    write_index(c.bundle, %{c.index | "schema" => "ehos.bundle/v9"})

    assert {:error, message} = Candidate.parts(c.bundle, c.export)
    assert message =~ "bundle.json is not a bundle.json of ehos.bundle/v1"

    write_index(c.bundle, Map.put(c.index, "openapi", file("openapi.json", "{}")))

    assert Candidate.parts(c.bundle, c.export) ==
             {:error, "bundle.json names an OpenAPI file: deploy a utility service with ehosctl"}
  end

  test "deploys the candidate as the administrator, through EHOS's API", c do
    mock_credential()

    Req.Test.stub(__MODULE__, fn conn ->
      assert {conn.method, conn.request_path} == {"POST", "/api/v1/deployments"}

      assert URI.decode_query(conn.query_string) == %{
               "environment" => "staging",
               "image" => @image
             }

      assert Plug.Conn.get_req_header(conn, "authorization") == ["Bearer eyJa.eyJb.sig"]
      assert Plug.Conn.get_req_header(conn, "host") == ["ehos.localhost"]

      assert ["multipart/form-data; boundary=" <> boundary] =
               Plug.Conn.get_req_header(conn, "content-type")

      {:ok, body, conn} = Plug.Conn.read_body(conn)

      assert parts(body, boundary) == [
               {"manifest", @manifest},
               {"graph", Enum.at(@graph, 0)},
               {"graph", Enum.at(@graph, 1)},
               {"assistant", @assistant},
               {"ei_export", @export}
             ]

      conn
      |> Plug.Conn.put_status(201)
      |> Req.Test.json(%{"deployment" => "d-1", "state" => "activating"})
    end)

    assert deploy(c) == {:ok, "Deployed the candidate to staging: deployment d-1, activating"}
  end

  test "says what EHOS refused, with its reasons", c do
    mock_credential()

    Req.Test.stub(__MODULE__, fn conn ->
      conn
      |> Plug.Conn.put_status(422)
      |> Req.Test.json(%{"error" => "invalid", "reasons" => ["manifest: is not one"]})
    end)

    assert deploy(c) ==
             {:error, "EHOS refused the deployment (422 invalid): \n  manifest: is not one"}
  end

  test "sends nothing when the bundle is not what bundle.json names", c do
    File.write!(Path.join(c.bundle, "ehos.manifest.json"), "{}")

    assert {:error, "ehos.manifest.json is not the file bundle.json names" <> _} = deploy(c)
  end

  defp parts(body, boundary) do
    body
    |> String.split("--" <> boundary)
    |> Enum.drop(1)
    |> Enum.drop(-1)
    |> Enum.map(fn part ->
      [headers, bytes] = String.split(part, "\r\n\r\n", parts: 2)
      [_, name] = Regex.run(~r/name="([^"]+)"/, headers)
      {name, String.replace_suffix(bytes, "\r\n", "")}
    end)
  end

  defp mock_credential do
    expect(CommandRunnerMock, :run, fn "kubectl", args ->
      assert [
               "--context",
               "k3d-ehos",
               "-n",
               "ehos-system",
               "exec",
               "deployment/ehos-governance",
               "-c",
               "governance",
               "--",
               "bin/ehos",
               "eval",
               script
             ] = args

      assert script =~ "CANDIDATE_CREDENTIAL"
      {~s(CANDIDATE_CREDENTIAL {"token":"eyJa.eyJb.sig"}\n), 0}
    end)
  end
end
