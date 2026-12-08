defmodule Ehos.EgressProxyTest do
  # D-125: the egress proxy's address, read once from the environment, and the options that
  # tunnel a request through it, the same for GitHub's keys and an assistant's client document.
  use ExUnit.Case, async: true

  alias Ehos.EgressProxy

  @moduletag evidence: "D-125"

  doctest EgressProxy

  test "the options tunnel a request through the proxy, with TLS still verified inside" do
    [proxy: proxy] =
      EgressProxy.from_env!(%{
        "EHOS_EGRESS_PROXY" => "t-egress-proxy.ehos-system.svc.cluster.local:3128"
      })

    assert EgressProxy.request_options(proxy) == [
             connect_options: [
               proxy:
                 {:http, "t-egress-proxy.ehos-system.svc.cluster.local", 3128,
                  [transport_opts: [timeout: 5000], tunnel_timeout: 5000]}
             ]
           ]
  end

  test "an address that is not host:port stops the node, and the refusal does not repeat it" do
    for address <- [
          "",
          "proxy",
          ":3128",
          "proxy:http",
          "proxy:0",
          "proxy:3128:1",
          "proxy:70000",
          "proxy:+3128",
          "proxy:0003128",
          "pro xy:3128",
          "proxy/a:3128"
        ] do
      assert_raise ArgumentError, "EHOS_EGRESS_PROXY must be host:port", fn ->
        EgressProxy.from_env!(%{"EHOS_EGRESS_PROXY" => address})
      end
    end
  end
end
