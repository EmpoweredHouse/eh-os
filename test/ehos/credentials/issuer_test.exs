defmodule Ehos.Credentials.IssuerTest do
  # #118: the issuer both discovery documents publish, with its jwks_uri (D-44, D-64), is HTTPS, or
  # plain HTTP on a loopback host alone. Its tests configure the node's credentials and role,
  # which every async test reads: not async.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Ehos.Credentials

  @moduletag evidence: "D-44"

  test "an HTTPS issuer, or plain HTTP on a loopback host, is served" do
    for issuer <- [
          "https://ehos.example.com",
          "https://ehos.example.com:8443",
          "https://10.0.0.1",
          "https://[::1]:4443",
          "http://localhost:4000",
          # A port written out that is its scheme's own, as config/dev.exs writes PORT=80.
          "http://localhost:80",
          "https://ehos.example.com:443",
          "http://127.0.0.1:4000",
          "http://[::1]:4000"
        ] do
      assert Credentials.check_issuer(issuer) == :ok, issuer
    end

    # This build's own, test.exs's.
    assert Credentials.check_issuer() == :ok
  end

  test "any other issuer is refused, and says why" do
    for issuer <- [
          # Plain HTTP beyond loopback.
          "http://ehos.example.com",
          "http://ehos.localhost",
          "http://10.0.0.1:4000",
          "http://LOCALHOST",
          # What parsers read differently: a browser takes the host to be evil.example.
          "http://evil.example\\@localhost",
          "http://user:secret@localhost",
          "https://user@ehos.example.com",
          # Not a scheme, a host and a port alone (RFC 8414 §2), or not an address at all.
          "https://ehos.example.com/",
          "https://ehos.example.com/ehos",
          "https://ehos.example.com?x=1",
          "https://ehos.example.com#x",
          "https:// ",
          # Hosts a browser reads as another address: 127.0.0.1, and 8.0.0.1 in octal.
          "https://127.1",
          "https://0x7f000001",
          "https://2130706433",
          "https://010.0.0.1",
          # Ports no address has.
          "http://localhost:0",
          "http://localhost:65536",
          "https://ehos.example.com:99999",
          "https://%20",
          "https://localhost:4000\n",
          "https://",
          "ehos.example.com",
          "ftp://ehos.example.com",
          nil
        ] do
      assert {:error, reason} = Credentials.check_issuer(issuer), inspect(issuer)
      assert reason =~ "governance.url"
    end
  end

  test "the governance plane does not start with such an issuer, and logs why" do
    configure(:issuer, "http://ehos.example.com")
    role = Application.fetch_env!(:ehos, :role)
    on_exit(fn -> Application.put_env(:ehos, :role, role) end)
    Application.put_env(:ehos, :role, :governance)

    assert {:error, reason} = Ehos.Application.preflight(:governance)
    assert reason =~ "http://ehos.example.com"

    log = capture_log(fn -> send(self(), {:started, Ehos.Application.start(:normal, [])}) end)
    assert_received {:started, {:error, ^reason}}
    assert log =~ "EHOS does not start: " <> reason

    # Without one at all, refused the same way rather than crashing.
    configure(:issuer, :unset)
    assert {:error, _reason} = Ehos.Application.preflight(:governance)
  end

  defp configure(key, value) do
    config = Application.fetch_env!(:ehos, Credentials)
    on_exit(fn -> Application.put_env(:ehos, Credentials, config) end)

    config =
      if value == :unset, do: Keyword.delete(config, key), else: Keyword.put(config, key, value)

    Application.put_env(:ehos, Credentials, config)
  end
end
