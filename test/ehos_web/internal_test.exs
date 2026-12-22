defmodule EhosWeb.InternalTest do
  use ExUnit.Case, async: true

  @moduletag :tmp_dir

  alias EhosWeb.Internal

  @given %{
    "port" => 4444,
    "directory" => "/etc/ehos/internal-tls",
    "audience" => "ehos-governance-internal",
    "account" => "system:serviceaccount:ehos-system:ehos-gateway"
  }

  @mcp_account "system:serviceaccount:ehos-system:ehos-mcp"
  @ei_account "system:serviceaccount:ehos-system:ehos-ei"

  test "reads the chart's internal listener, its pool and its bound defaulted" do
    assert Internal.from_env!(%{"EHOS_INTERNAL_LISTENER" => JSON.encode!(@given)}) == %{
             port: 4444,
             directory: "/etc/ehos/internal-tls",
             audience: "ehos-governance-internal",
             account: "system:serviceaccount:ehos-system:ehos-gateway",
             pool_size: 3,
             connections: 32,
             mcp_account: nil,
             mcp_pool_size: 3,
             ei_account: nil,
             ei_pool_size: 3
           }

    assert Internal.from_env!(%{}) == nil
    assert Internal.from_env!(%{"EHOS_INTERNAL_LISTENER" => ""}) == nil
  end

  test "refuses settings it cannot read, so the governance plane does not start on them" do
    for value <- [
          "[]",
          JSON.encode!(Map.delete(@given, "account")),
          JSON.encode!(Map.put(@given, "poolSize", 0)),
          JSON.encode!(Map.put(@given, "connections", "many")),
          JSON.encode!(Map.put(@given, "mcpPoolSize", 21)),
          JSON.encode!(Map.put(@given, "mcpAccount", @given["account"])),
          JSON.encode!(Map.put(@given, "mcpAccount", 7)),
          JSON.encode!(Map.put(@given, "eiPoolSize", 0)),
          JSON.encode!(Map.put(@given, "eiAccount", @given["account"])),
          JSON.encode!(
            Map.merge(@given, %{"mcpAccount" => @mcp_account, "eiAccount" => @mcp_account})
          ),
          JSON.encode!(Map.put(@given, "eiAccount", 7))
        ] do
      assert_raise ArgumentError, fn ->
        Internal.from_env!(%{"EHOS_INTERNAL_LISTENER" => value})
      end
    end
  end

  test "starts nothing without settings, and a pool, the ends' supervisor, the tokens, the certificate and the listener with them" do
    assert Internal.children(nil) == []

    settings = Internal.from_env!(%{"EHOS_INTERNAL_LISTENER" => JSON.encode!(@given)})
    children = Internal.children(settings)

    assert length(children) == 5

    options = Internal.listener_options(settings)
    assert options[:scheme] == :https
    assert options[:port] == 4444
    assert options[:thousand_island_options][:num_connections] == 32
    assert options[:thousand_island_options][:transport_options][:versions] == [:"tlsv1.3"]

    assert {EhosWeb.Internal.Router, router} = options[:plug]
    assert router[:repo] == Ehos.DataAccess.GatewayPool
    assert router[:ending] == Ehos.DataAccess.GatewayEnding
    assert options[:thousand_island_options][:num_acceptors] == 1
    assert router[:account] == "system:serviceaccount:ehos-system:ehos-gateway"
    assert router[:mcp_account] == nil
    assert router[:ei_account] == nil
  end

  @tag evidence: "D-214"
  test "with the mcp role's account, starts its pool beside the gateway's and admits it" do
    given =
      Map.merge(@given, %{
        "mcpAccount" => "system:serviceaccount:ehos-system:ehos-mcp",
        "mcpPoolSize" => 5
      })

    settings = Internal.from_env!(%{"EHOS_INTERNAL_LISTENER" => JSON.encode!(given)})
    assert settings.mcp_account == "system:serviceaccount:ehos-system:ehos-mcp"
    assert settings.mcp_pool_size == 5

    children = Internal.children(settings)
    assert length(children) == 6
    assert Enum.any?(children, &(&1.id == Ehos.SignIn.AssistantPool))

    {EhosWeb.Internal.Router, router} = Internal.listener_options(settings)[:plug]
    assert router[:mcp_repo] == Ehos.SignIn.AssistantPool
    assert router[:mcp_account] == "system:serviceaccount:ehos-system:ehos-mcp"
  end

  @tag evidence: "D-EI"
  test "with the ei role's account, starts its pool beside the others' and admits it" do
    given =
      Map.merge(@given, %{
        "mcpAccount" => @mcp_account,
        "eiAccount" => @ei_account,
        "eiPoolSize" => 4
      })

    settings = Internal.from_env!(%{"EHOS_INTERNAL_LISTENER" => JSON.encode!(given)})
    assert {settings.ei_account, settings.ei_pool_size} == {@ei_account, 4}

    children = Internal.children(settings)
    assert length(children) == 7
    assert Enum.any?(children, &(&1.id == Ehos.EiReads.Pool))

    {EhosWeb.Internal.Router, router} = Internal.listener_options(settings)[:plug]
    assert router[:ei_repo] == Ehos.EiReads.Pool
    assert router[:ei_account] == @ei_account
  end

  # The options the listener is given, not only their shape: TLS 1.3 alone refuses an option of
  # TLS 1.2's, and the governance plane would not start.
  test "its listener starts with its certificate, over TLS 1.3 alone", %{tmp_dir: dir} do
    san = {:Extension, {2, 5, 29, 17}, false, [{:dNSName, ~c"localhost"}]}

    %{cert: cert, key: {:ECPrivateKey, key}} =
      :public_key.pkix_test_data(%{
        root: [key: {:namedCurve, :secp256r1}, digest: :sha256],
        peer: [digest: :sha256, key: {:namedCurve, :secp256r1}, extensions: [san]]
      })
      |> Map.new()

    File.write!(
      Path.join(dir, "tls.crt"),
      :public_key.pem_encode([{:Certificate, cert, :not_encrypted}])
    )

    File.write!(
      Path.join(dir, "tls.key"),
      :public_key.pem_encode([{:ECPrivateKey, key, :not_encrypted}])
    )

    settings =
      Internal.from_env!(%{
        "EHOS_INTERNAL_LISTENER" => JSON.encode!(%{@given | "directory" => dir, "port" => 4444})
      })

    start_supervised!(
      {EhosWeb.TLSCertificate, directory: dir, name: EhosWeb.Internal.Certificate}
    )

    options = settings |> Internal.listener_options() |> Keyword.merge(port: 0, ip: :loopback)
    assert {:ok, _pid} = start_supervised({Bandit, options})
  end
end
