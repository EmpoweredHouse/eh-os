defmodule Ehos.Operator.EgressProxyTest do
  # D-135 (#918): each application's proxy is configured as the governance plane's is, so the
  # check of the name in each tunnel (#692) is the same in both.
  use ExUnit.Case, async: true

  alias Ehos.Operator.EgressProxy

  @chart Path.expand("../../../deploy/charts/ehos", __DIR__)

  # The chart's own rendering of the governance plane's proxy, for `hosts`: what the chart writes
  # into the ConfigMap the proxy reads.
  defp chart(hosts) do
    {output, 0} =
      System.cmd(
        "helm",
        ["template", "ehos", @chart, "--namespace", "ehos-system"] ++
          ["--set", "image.digest=sha256:" <> String.duplicate("a", 64)] ++
          ["--set", "governance.host=ehos.localhost"] ++
          ["--set-json", "governance.egress.proxy.allowedHosts=" <> Jason.encode!(hosts)] ++
          ["--show-only", "templates/governance-egress.yaml"],
        stderr_to_stdout: true
      )

    output
    |> YamlElixir.read_all_from_string!()
    |> Enum.find(&(&1["kind"] == "ConfigMap"))
    |> Map.fetch!("data")
  end

  test "the configuration and the helper are the chart's, for the governance plane's hosts" do
    hosts = ["token.actions.githubusercontent.com", "example.com"]
    data = chart(hosts)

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
end
