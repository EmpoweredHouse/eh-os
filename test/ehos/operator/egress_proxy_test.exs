defmodule Ehos.Operator.EgressProxyTest do
  # D-135 (#918): each application's proxy is configured as the governance plane's is, so the
  # check of the name in each tunnel (#692) is the same in both.
  use ExUnit.Case, async: true

  alias Ehos.Operator.{EgressProxy, Workload}

  @chart Path.expand("../../../deploy/charts/ehos", __DIR__)

  # The chart's own rendering of the governance plane's proxy, for `hosts`: what the chart writes
  # into the ConfigMap the proxy reads. No AI assistant's host (D-219) and no license server's host
  # (D-212, #2665), which the chart admits by default, is added to them.
  defp chart(hosts) do
    {output, 0} =
      System.cmd(
        "helm",
        ["template", "ehos", @chart, "--namespace", "ehos-system"] ++
          ["--set", "image.digest=sha256:" <> String.duplicate("a", 64)] ++
          ["--set", "governance.host=ehos.localhost"] ++
          ["--set-json", "governance.egress.proxy.allowedHosts=" <> Jason.encode!(hosts)] ++
          ["--set-json", "governance.assistants.clientHosts=[]"] ++
          ["--set", "governance.license.serverUrl="] ++
          ["--show-only", "templates/governance-egress.yaml"],
        stderr_to_stdout: true
      )

    YamlElixir.read_all_from_string!(output)
  end

  defp chart_config(hosts),
    do: hosts |> chart() |> Enum.find(&(&1["kind"] == "ConfigMap")) |> Map.fetch!("data")

  defp settings, do: Ehos.OperatorSettings.environment()

  defp workload do
    {:ok, workload} =
      Workload.from_deployment(%{
        "spec" => %{
          "application" => "ledger",
          "environment" => "production",
          "image" => "ghcr.io/empoweredhouse/ledger@sha256:" <> String.duplicate("a", 64),
          "serves" => [%{"name" => "web", "port" => 4000, "public" => true}],
          "health" => %{"port" => 4001, "ready" => "/ready", "live" => "/live"},
          "egress" => [
            %{"host" => "register.example.gov", "port" => 443},
            %{"host" => "files.example.org", "port" => 8443}
          ]
        }
      })

    workload
  end

  test "the configuration and the helper are the chart's, for the governance plane's hosts" do
    hosts = ["token.actions.githubusercontent.com", "example.com"]
    data = chart_config(hosts)

    assert EgressProxy.config(Enum.map(hosts, &{&1, 443})) == data["squid.conf"]
    assert EgressProxy.sni_given() == data["sni-given.sh"]
  end

  test "each host is admitted on its own port alone, by its CONNECT name and its hello's name" do
    config = EgressProxy.config([{"register.example.gov", 443}, {"files.example.org", 8443}])

    assert config =~ "acl host_1 dstdomain -n register.example.gov\nacl port_1 port 443\n"
    assert config =~ "acl host_2 dstdomain -n files.example.org\nacl port_2 port 8443\n"
    assert config =~ "acl name_2 ssl::server_name --client-requested files.example.org\n"

    assert config =~
             "http_access deny !CONNECT\nhttp_access allow CONNECT host_1 port_1\n" <>
               "http_access allow CONNECT host_2 port_2\nhttp_access deny all\n"

    assert config =~
             "ssl_bump peek client_hello\nssl_bump terminate !names_a_server\n" <>
               "ssl_bump splice host_1 port_1 name_1\nssl_bump splice host_2 port_2 name_2\n" <>
               "ssl_bump terminate all\n"
  end

  # #1390: the line is kept in the application's logs, and a refused plain HTTP request can hold a
  # credential in its path or its query.
  test "a line names the host and port asked for, never a path, and a probe has none" do
    lines = [{"register.example.gov", 443}] |> EgressProxy.config() |> String.split("\n")

    assert ("logformat egress %Ss/%03>Hs %rm %#>rd:%>rP sni=%#.255ssl::>sni " <>
              "tls=%ssl::bump_mode from=%>a to=%<a:%<p sent=%>st received=%<st ms=%tr") in lines

    assert "acl asked has request" in lines

    assert Enum.filter(lines, &(&1 =~ ~r/^access_log/)) == [
             "access_log stdio:/dev/stdout logformat=egress asked"
           ]
  end

  # The chart's admission refuses a proxy's rule that leaves out fewer ranges than its own.
  test "a workload's proxy leaves out of public addresses the ranges the chart's proxy does" do
    [governance_proxy] =
      chart(["token.actions.githubusercontent.com"])
      |> Enum.filter(
        &(&1["kind"] == "NetworkPolicy" and &1["spec"]["policyTypes"] == ["Ingress", "Egress"])
      )

    [_dns, %{"to" => [%{"ipBlock" => chart_block}]}] = governance_proxy["spec"]["egress"]

    rule =
      EgressProxy.objects(workload(), settings())
      |> Enum.find(&(&1["kind"] == "NetworkPolicy"))

    [_dns, %{"to" => [%{"ipBlock" => block}]}] = rule["spec"]["egress"]
    assert Enum.sort(block["except"]) == Enum.sort(chart_block["except"])
  end

  describe "a workload's proxy, as the chart's admission holds it (#918)" do
    test "is in ehos-egress, each object labelled with its application and environment" do
      objects = EgressProxy.objects(workload(), settings())

      assert Enum.map(objects, & &1["kind"]) == [
               "ConfigMap",
               "Service",
               "NetworkPolicy",
               "Deployment"
             ]

      for object <- objects do
        assert object["metadata"]["namespace"] == "ehos-egress"
        labels = object["metadata"]["labels"]
        assert labels["app.kubernetes.io/component"] == "egress-proxy"
        assert labels["ehos.empowered.house/application"] == "ledger"
        assert labels["ehos.empowered.house/environment"] == "production"
      end
    end

    # D-143 (#1039): the proxy is the application's, and runs as its environment's class.
    test "runs as its environment's PriorityClass, and as none when the type is not known" do
      class = fn workload ->
        EgressProxy.objects(workload, settings())
        |> Enum.find(&(&1["kind"] == "Deployment"))
        |> get_in(["spec", "template", "spec", "priorityClassName"])
      end

      assert class.(%{workload() | environment_type: :production}) == "ehos-production"
      assert class.(%{workload() | environment_type: :ephemeral}) == "ehos-ephemeral"
      assert class.(workload()) == nil
    end

    test "runs EHOS's own image, its pods labelled as its selector alone, with no token and no variable" do
      deployment =
        Enum.find(EgressProxy.objects(workload(), settings()), &(&1["kind"] == "Deployment"))

      spec = deployment["spec"]
      pod = spec["template"]["spec"]

      assert spec["template"]["metadata"]["labels"] == spec["selector"]["matchLabels"]
      assert Enum.map(pod["containers"], & &1["image"]) == [settings().image]
      assert pod["automountServiceAccountToken"] == false
      # D-243: Squid and the shell read the image's own variables alone.
      assert pod["enableServiceLinks"] == false
      assert Enum.map(pod["containers"], &Map.take(&1, ["env", "envFrom"])) == [%{}]

      assert Enum.all?(
               pod["volumes"],
               &(Map.has_key?(&1, "configMap") or Map.has_key?(&1, "emptyDir"))
             )
    end

    test "requests memory with a limit, and asks for no CPU limit" do
      deployment =
        Enum.find(EgressProxy.objects(workload(), settings()), &(&1["kind"] == "Deployment"))

      [container] = deployment["spec"]["template"]["spec"]["containers"]

      assert container["resources"] == %{
               "requests" => %{"cpu" => "10m", "memory" => "32Mi", "ephemeral-storage" => "16Mi"},
               "limits" => %{"memory" => "160Mi", "ephemeral-storage" => "64Mi"}
             }

      assert container["resources"] == EgressProxy.resources()
    end

    test "admits in its workload alone, and out DNS and the declared ports of public addresses" do
      rule =
        Enum.find(EgressProxy.objects(workload(), settings()), &(&1["kind"] == "NetworkPolicy"))

      assert rule["spec"]["policyTypes"] == ["Ingress", "Egress"]
      assert [%{"from" => [from]}] = rule["spec"]["ingress"]

      assert from["namespaceSelector"]["matchLabels"] == %{
               "kubernetes.io/metadata.name" => "ehos-env-production"
             }

      assert [_dns, %{"to" => [%{"ipBlock" => block}], "ports" => ports}] = rule["spec"]["egress"]
      assert block["cidr"] == "0.0.0.0/0"
      assert "10.0.0.0/8" in block["except"] and "169.254.0.0/16" in block["except"]
      assert Enum.map(ports, & &1["port"]) == [443, 8443]
    end

    test "is nothing for a workload that names no host" do
      assert EgressProxy.objects(%{workload() | egress: []}, settings()) == []
    end
  end
end
