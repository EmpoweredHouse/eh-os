defmodule Ehos.Dev.LedgerTest do
  use ExUnit.Case, async: true

  @source Ehos.Dev.path("test/apps/ledger")

  import Hammox

  alias Ehos.Dev.CommandRunnerMock
  alias Ehos.Dev.Ledger
  alias EhosPlatform.Failure

  doctest Ledger

  setup :verify_on_exit!

  @digest "sha256:" <> String.duplicate("cd", 32)
  @ca_pem "-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n"

  describe "deploy/1" do
    test "fetches the dependencies on this machine, builds the image, and applies it by digest" do
      calls = mock_programs_recording()

      assert {:ok, "ledger is running in ledger-staging (image #{@digest})"} == deploy()

      assert [
               {:run_in, @source, "mix", ["deps.get", "--only", "prod"]},
               {"docker", ["build", "--tag", "localhost:5111/ledger:dev", @source]},
               {"docker", ["push", "localhost:5111/ledger:dev"]},
               {"kubectl", ["--context", "k3d-ehos", "apply", "-f", _dir]},
               {"kubectl", ["--context", "k3d-ehos", "-n", "ledger-staging", "wait" | _]},
               {"kubectl",
                ["--context", "k3d-ehos", "-n", "ledger-staging", "rollout", "status" | _]}
             ] =
               calls.()
               |> Enum.reject(&match?({:applied, _files}, &1))
               |> Enum.drop_while(&(not match?({:run_in, _, _, _}, &1)))
    end

    test "applies the manifest with the image it pushed, and the CA's certificate beside it" do
      calls = mock_programs_recording()

      assert deploy() == {:ok, "ledger is running in ledger-staging (image #{@digest})"}

      assert [files] = for({:applied, files} <- calls.(), do: files)
      assert files |> Map.keys() |> Enum.sort() == ["1-ledger.json", "2-ehos-ca.json"]

      assert %{"kind" => "List", "items" => [%{"kind" => "Namespace"} | _] = items} =
               Jason.decode!(files["1-ledger.json"])

      assert images(items) ==
               List.duplicate("k3d-ehos-registry.localhost:5111/ledger@#{@digest}", 2)

      assert %{
               "kind" => "ConfigMap",
               "metadata" => %{"name" => "ehos-ca", "namespace" => "ledger-staging"},
               "data" => %{"ca.crt" => @ca_pem}
             } = Jason.decode!(files["2-ehos-ca.json"])
    end

    test "refuses before building when there is no cluster" do
      calls = mock_programs_recording(exists: false)

      assert deploy() == {:error, "There is no cluster ehos. Run `mix ehos.cluster up`"}
      refute Enum.any?(calls.(), &match?({"docker", _}, &1))
    end

    test "stops, with Mix's output, when the dependencies cannot be fetched" do
      calls =
        mock_programs_recording(deps: {"could not read Username for 'https://github.com'\n", 1})

      assert deploy() ==
               {:error,
                "`mix deps.get` failed with exit status 1:\n" <>
                  "could not read Username for 'https://github.com'\n"}

      refute Enum.any?(calls.(), &match?({"docker", _}, &1))
    end

    test "fails with kubectl's output when ledger does not become ready" do
      mock_programs_recording(rollout: {"error: timed out waiting for the condition\n", 1})

      assert deploy() ==
               {:error,
                %Failure{
                  said: "`kubectl` failed with exit status 1.",
                  tool_output: [{"kubectl", "error: timed out waiting for the condition\n"}]
                }}
    end
  end

  describe "render/2" do
    @image "registry/ledger@sha256:" <> String.duplicate("cd", 32)
    @refused "test/apps/ledger/deploy/ledger.yaml has a container whose image is "
    @object "apiVersion: v1\nkind: Pod\n"

    test "puts the image in every container and init container, and nothing else changes" do
      manifest = """
      apiVersion: apps/v1
      kind: Deployment
      spec:
        template:
          spec:
            initContainers:
              - name: migrate
                image: LEDGER_IMAGE
            containers:
              - name: ledger
                image: LEDGER_IMAGE
      """

      assert {:ok, json} = Ledger.render(manifest, @image)

      assert %{"items" => [item]} = Jason.decode!(json)
      assert images([item]) == [@image, @image]

      assert item["spec"]["template"]["spec"]["containers"] == [
               %{"name" => "ledger", "image" => @image}
             ]
    end

    test "writes the image as given, whatever characters it holds" do
      image = "127.0.0.1:5001/ledger\\0&@sha256:ab"

      assert {:ok, json} =
               Ledger.render(@object <> "containers:\n  - image: LEDGER_IMAGE\n", image)

      assert images(Jason.decode!(json)["items"]) == [image]
    end

    test "refuses a manifest where any container names another image" do
      for other <- [
            "containers:\n  - image: ledger:latest\n",
            "containers:\n  - image: LEDGER_IMAGE\n---\n#{@object}containers:\n  - image: ledger:latest\n",
            "containers:\n  - image: LEDGER_IMAGE_X\n",
            "containers:\n  - name: no-image\n",
            # however the YAML writes it: a tab, flow style, a merge key
            "containers:\n  - image: LEDGER_IMAGE\n  - name: b\n    image:\tx\n",
            "containers:\n  - image: LEDGER_IMAGE\ninitContainers: [{name: b, image: x}]\n",
            "base: &base\n  image: x\ncontainers:\n  - image: LEDGER_IMAGE\n  - <<: *base\n    name: b\n"
          ] do
        assert {:error, @refused <> _} = Ledger.render(@object <> other, @image), other
      end
    end

    test "leaves out empty documents, and refuses one that is not a Kubernetes object" do
      one = "apiVersion: v1\nkind: Pod\nspec:\n  containers:\n    - image: LEDGER_IMAGE\n"

      assert {:ok, json} = Ledger.render(one <> "---\n# nothing\n---\n", @image)
      assert [%{"kind" => "Pod"}] = Jason.decode!(json)["items"]

      for other <- [
            "just a string\n",
            "- containers: [{image: LEDGER_IMAGE}]\n",
            "kind: Pod\n",
            "apiVersion:\nkind:\n"
          ] do
        assert {:error, "test/apps/ledger/deploy/ledger.yaml has a document that is not" <> _} =
                 Ledger.render(one <> "---\n" <> other, @image),
               other
      end
    end

    test "refuses containers that are not a list, and checks ephemeral containers too" do
      pod = "apiVersion: v1\nkind: Pod\nspec:\n"

      assert {:error,
              "test/apps/ledger/deploy/ledger.yaml has containers that are not a list" <> _} =
               Ledger.render(pod <> "  containers: {image: LEDGER_IMAGE}\n", @image)

      assert {:error, @refused <> _} =
               Ledger.render(
                 pod <>
                   "  containers: [{image: LEDGER_IMAGE}]\n  ephemeralContainers: [{image: x}]\n",
                 @image
               )
    end

    test "refuses a key that is not a string, anywhere, which JSON would turn into one" do
      for manifest <- [
            "spec:\n  initContainers:\n    - image: LEDGER_IMAGE\n  ? [containers]\n  : - image: x\n",
            "spec:\n  containers:\n    - image: LEDGER_IMAGE\n      ? [image]\n      : x\n",
            "spec:\n  containers:\n    - image: LEDGER_IMAGE\n      ? {a: b}\n      : c\n"
          ] do
        assert {:error,
                "test/apps/ledger/deploy/ledger.yaml has a key that is not a string: " <> _} =
                 Ledger.render(@object <> manifest, @image),
               manifest
      end
    end

    test "checks containers declared inside a container too" do
      manifest =
        @object <>
          "spec:\n  containers:\n    - image: LEDGER_IMAGE\n      x:\n        initContainers:\n" <>
          "          - image: nginx\n"

      assert {:error, @refused <> _} = Ledger.render(manifest, @image)
    end

    test "puts the image in a container declared inside a container, and accepts an empty list" do
      manifest =
        @object <>
          "spec:\n  initContainers:\n  containers:\n    - image: LEDGER_IMAGE\n      x:\n" <>
          "        initContainers:\n          - image: LEDGER_IMAGE\n"

      assert {:ok, json} = Ledger.render(manifest, @image)

      assert %{"items" => [%{"spec" => %{"initContainers" => nil, "containers" => [container]}}]} =
               Jason.decode!(json)

      assert container == %{
               "image" => @image,
               "x" => %{"initContainers" => [%{"image" => @image}]}
             }
    end

    test "refuses a value JSON cannot write" do
      manifest =
        @object <> "spec:\n  containers:\n    - image: LEDGER_IMAGE\n  x: !!binary /w==\n"

      assert {:error, "test/apps/ledger/deploy/ledger.yaml cannot be written as JSON: " <> _} =
               Ledger.render(manifest, @image)
    end

    test "refuses a manifest with no container, the placeholder in a comment included" do
      for manifest <- [
            "apiVersion: v1\nkind: Service\n",
            "# LEDGER_IMAGE is replaced\napiVersion: v1\nkind: Service\n"
          ] do
        assert Ledger.render(manifest, @image) ==
                 {:error, "test/apps/ledger/deploy/ledger.yaml names no image LEDGER_IMAGE"}
      end
    end

    test "refuses a manifest it cannot read as YAML" do
      assert {:error, "test/apps/ledger/deploy/ledger.yaml is not valid YAML: " <> _} =
               Ledger.render(
                 @object <> "containers:\n  - image: LEDGER_IMAGE\nkey: [unclosed\n",
                 @image
               )
    end

    test "the application's manifest runs the image in both of its containers, namespace first" do
      manifest = File.read!(Ehos.Dev.path("test/apps/ledger/deploy/ledger.yaml"))

      assert {:ok, json} = Ledger.render(manifest, @image)
      assert %{"items" => [%{"kind" => "Namespace"} | _] = items} = Jason.decode!(json)
      assert images(items) == [@image, @image]
    end
  end

  # The image of every container and init container in the objects, in document order.
  defp images(objects) do
    for object <- List.wrap(objects),
        %{} = spec <- [get_in(object, ["spec", "template", "spec"]) || object],
        container <- (spec["initContainers"] || []) ++ (spec["containers"] || []),
        do: container["image"]
  end

  defp deploy, do: Ledger.deploy(runner: CommandRunnerMock)

  # Stubs every program with success and returns a function listing the calls made, in order, with
  # the files a `kubectl apply -f <dir>` found there, read before the directory is deleted.
  #
  #   * `:exists` — whether `k3d cluster get` finds the cluster (by default, it does);
  #   * `:deps` — what `mix deps.get` returns;
  #   * `:rollout` — what `kubectl rollout status` returns.
  defp mock_programs_recording(opts \\ []) do
    {:ok, agent} = Agent.start_link(fn -> [] end)
    record = fn call -> Agent.update(agent, &[call | &1]) end
    exists? = Keyword.get(opts, :exists, true)

    stub(CommandRunnerMock, :run_in, fn dir, program, args ->
      record.({:run_in, dir, program, args})
      Keyword.get(opts, :deps, {"", 0})
    end)

    stub(CommandRunnerMock, :run, fn program, args ->
      record.({program, args})

      case {program, args} do
        {"k3d", ["cluster", "get", _name, "--output", "json"]} ->
          {k3d_description(), 0}

        {"k3d", ["cluster", "get", _name]} ->
          cluster_get(exists?)

        {"kubectl", [_, _, "get", "secret" | _]} ->
          {Base.encode64(@ca_pem), 0}

        # D-148: the cluster runs the k3s release deploy/k3d/ehos.yaml pins.
        {"kubectl", [_, _, "get", "nodes" | _]} ->
          {"v1.37.1+k3s1", 0}

        {"docker", ["push" | _]} ->
          {"dev: digest: #{@digest} size: 856\n", 0}

        {"kubectl", [_, _, "apply", "-f", dir]} ->
          record.({:applied, Map.new(File.ls!(dir), &{&1, File.read!(Path.join(dir, &1))})})
          {"", 0}

        {"kubectl", [_, _, "-n", _, "rollout", "status" | _]} ->
          Keyword.get(opts, :rollout, {"", 0})

        _other ->
          {"", 0}
      end
    end)

    fn -> agent |> Agent.get(& &1) |> Enum.reverse() end
  end

  defp cluster_get(true), do: {"", 0}
  defp cluster_get(false), do: {"not found", 1}

  defp k3d_description do
    Jason.encode!([
      %{
        "name" => "ehos",
        "nodes" => [
          %{
            "role" => "loadbalancer",
            "portMappings" => %{"443/tcp" => [%{"HostIp" => "", "HostPort" => "443"}]}
          }
        ]
      }
    ])
  end
end
