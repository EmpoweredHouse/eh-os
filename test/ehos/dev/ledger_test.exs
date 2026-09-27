defmodule Ehos.Dev.LedgerTest do
  use ExUnit.Case, async: true

  import Mox

  alias Ehos.Dev.CommandRunnerMock
  alias Ehos.Dev.Ledger

  doctest Ledger

  setup :verify_on_exit!

  @digest "sha256:" <> String.duplicate("cd", 32)
  @ca_pem "-----BEGIN CERTIFICATE-----\nMIIB\n-----END CERTIFICATE-----\n"

  describe "deploy/1" do
    test "fetches the dependencies on this machine, builds the image, and applies it by digest" do
      calls = record_calls()

      assert {:ok, "ledger is running in ledger-staging (image #{@digest})"} == deploy()

      assert [
               {:run_in, "test/apps/ledger", "mix", ["deps.get", "--only", "prod"]},
               {"docker", ["build", "--tag", "localhost:5111/ledger:dev", "test/apps/ledger"]},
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
      calls = record_calls()

      assert {:ok, _message} = deploy()

      assert [files] = for({:applied, files} <- calls.(), do: files)
      assert ["1-ledger.yaml", "2-ehos-ca.json"] = files |> Map.keys() |> Enum.sort()

      manifest = files["1-ledger.yaml"]
      refute manifest =~ "image: LEDGER_IMAGE"
      assert manifest =~ "image: k3d-ehos-registry.localhost:5111/ledger@#{@digest}"

      assert %{
               "kind" => "ConfigMap",
               "metadata" => %{"name" => "ehos-ca", "namespace" => "ledger-staging"},
               "data" => %{"ca.crt" => @ca_pem}
             } = Jason.decode!(files["2-ehos-ca.json"])
    end

    test "refuses before building when there is no cluster" do
      calls = record_calls(exists: false)

      assert {:error, "There is no cluster ehos. Run `mix ehos.cluster up`"} = deploy()
      refute Enum.any?(calls.(), &match?({"docker", _}, &1))
    end

    test "stops, with Mix's output, when the dependencies cannot be fetched" do
      calls = record_calls(deps: {"could not read Username for 'https://github.com'\n", 1})

      assert {:error, "`mix deps.get` failed with exit status 1:\ncould not read Username" <> _} =
               deploy()

      refute Enum.any?(calls.(), &match?({"docker", _}, &1))
    end

    test "fails with kubectl's output when ledger does not become ready" do
      record_calls(rollout: {"error: timed out waiting for the condition\n", 1})

      assert {:error, "`kubectl` failed with exit status 1:\nerror: timed out" <> _} = deploy()
    end
  end

  describe "render/2" do
    test "refuses a manifest whose image field names another image" do
      assert {:error,
              "test/apps/ledger/deploy/ledger.yaml has an image field that does not " <> _} =
               Ledger.render("image: ledger:latest\n", "registry/ledger@#{@digest}")
    end

    test "refuses a manifest with no image field" do
      assert {:error, "test/apps/ledger/deploy/ledger.yaml names no image LEDGER_IMAGE"} =
               Ledger.render("kind: Service\n", "registry/ledger@#{@digest}")
    end

    test "refuses a manifest that names the placeholder only outside an image field" do
      manifest = "# LEDGER_IMAGE is replaced\nkind: Service\n"

      assert {:error, "test/apps/ledger/deploy/ledger.yaml names no image LEDGER_IMAGE"} =
               Ledger.render(manifest, "registry/ledger@#{@digest}")
    end

    test "refuses a manifest where one image field no longer names the placeholder" do
      manifest = "image: LEDGER_IMAGE\n---\n          image: ledger:latest\n"

      assert {:error, _message} = Ledger.render(manifest, "registry/ledger@#{@digest}")
    end

    test "refuses a field that only starts with the placeholder" do
      assert {:error, _message} =
               Ledger.render("image: LEDGER_IMAGE_X\n", "registry/ledger@#{@digest}")
    end

    test "checks an image field that opens a list item too" do
      manifest = "containers:\n  - image: ledger:latest\n    name: ledger\n"

      assert {:error, _message} = Ledger.render(manifest, "registry/ledger@#{@digest}")

      assert {:ok, "  - image: registry/ledger@#{@digest}\n"} ==
               Ledger.render("  - image: LEDGER_IMAGE\n", "registry/ledger@#{@digest}")
    end

    test "writes the image as given, whatever characters it starts with or holds" do
      image = "127.0.0.1:5001/ledger\\0@#{@digest}"

      assert {:ok, "  image: " <> ^image <> "\n"} =
               Ledger.render("  image: LEDGER_IMAGE\n", image)
    end

    test "refuses a container whose image the placeholder's pattern cannot see" do
      image = "registry/ledger@#{@digest}"
      refused = "test/apps/ledger/deploy/ledger.yaml has a container that would run another image"

      for other <- [
            # a tab after the colon
            "containers:\n  - name: a\n    image: LEDGER_IMAGE\n  - name: b\n    image:\tx\n",
            # flow style
            "containers:\n  - name: a\n    image: LEDGER_IMAGE\ninitContainers: [{name: b, image: x}]\n",
            # a merge key, from a map whose key is quoted
            "base: &base\n  \"image\": x\ncontainers:\n  - name: a\n    image: LEDGER_IMAGE\n" <>
              "  - <<: *base\n    name: b\n"
          ] do
        assert {:error, message} = Ledger.render(other, image)
        assert message =~ refused, other
      end
    end

    test "refuses a manifest it cannot read as YAML" do
      assert {:error, "test/apps/ledger/deploy/ledger.yaml is not valid YAML: " <> _} =
               Ledger.render(
                 "image: LEDGER_IMAGE\nkey: [unclosed\n",
                 "registry/ledger@#{@digest}"
               )
    end

    test "the application's manifest names the image to replace in both containers" do
      manifest = File.read!("test/apps/ledger/deploy/ledger.yaml")

      assert {:ok, rendered} = Ledger.render(manifest, "registry/ledger@#{@digest}")
      assert length(Regex.scan(~r/image: registry\/ledger@sha256:/, rendered)) == 2
    end
  end

  defp deploy, do: Ledger.deploy(runner: CommandRunnerMock)

  # Stubs every program with success and returns a function listing the calls made, in order, with
  # the files a `kubectl apply -f <dir>` found there, read before the directory is deleted.
  #
  #   * `:exists` — whether `k3d cluster get` finds the cluster (by default, it does);
  #   * `:deps` — what `mix deps.get` returns;
  #   * `:rollout` — what `kubectl rollout status` returns.
  defp record_calls(opts \\ []) do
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
