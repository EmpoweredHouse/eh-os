defmodule Ehos.Credentials.IssuerTest do
  # #118: the issuer both discovery documents publish, with its jwks_uri (D-44, D-64), is HTTPS, or
  # plain HTTP on a loopback host alone. It changes no configuration: every test reads the issuer.
  use ExUnit.Case, async: true

  alias Ehos.Credentials

  @moduletag evidence: "D-44"

  setup {Ehos.SettingsStubs, :real}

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
    assert Credentials.check_issuer(Credentials.issuer()) == :ok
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

  test "a refused issuer's reason shows its scheme, host and port, and nothing that can hold a secret" do
    for issuer <- [
          "http://user:secret@localhost",
          "https://ehos.example.com?token=secret",
          "https://ehos.example.com#secret",
          "https://ehos.example.com/secret",
          "http://ehos.example.com:8080/?secret"
        ] do
      assert {:error, reason} = Credentials.check_issuer(issuer)
      refute reason =~ "secret", issuer
      assert reason =~ "with more, not shown", issuer
    end

    assert {:error, reason} = Credentials.check_issuer("http://ehos.example.com:8080")
    assert reason =~ ~s("http://ehos.example.com:8080":)

    # A string that is no address at all is not repeated.
    assert {:error, reason} = Credentials.check_issuer("secret-not-a-url")
    refute reason =~ "secret"

    # Without one at all, refused the same way rather than crashing.
    assert {:error, _reason} = Credentials.check_issuer(nil)
  end

  # The start refused for a reason preflight/2 gives, and that reason logged, is
  # Ehos.Credentials.LifetimeTest's.
  test "the governance plane's preflight asks it of the issuer it is given" do
    assert Ehos.Application.preflight(:governance) == :ok

    assert {:error, reason} =
             Ehos.Application.preflight(:governance,
               max_lifetime: 600,
               issuer: "http://ehos.example.com"
             )

    assert reason =~ "the credentials' issuer"
  end
end
