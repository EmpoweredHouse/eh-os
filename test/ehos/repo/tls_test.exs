defmodule Ehos.Repo.TLSTest do
  use ExUnit.Case, async: true

  alias Ehos.Repo.TLS

  doctest TLS

  @moduletag evidence: "D-30"

  @ca "/etc/ehos/database-ca/ca.crt"

  describe "from_env/2" do
    test "verifies against the system's trust store when nothing is set, or only verify" do
      for tls <- [nil, "", "verify"], ca <- [nil, ""] do
        assert TLS.from_env(tls, ca) == true
      end
    end

    test "verifies against the CA certificate when one is given" do
      for tls <- [nil, "", "verify"] do
        assert TLS.from_env(tls, @ca) == [cacertfile: @ca]
      end
    end

    test "connects unencrypted only when told to" do
      assert TLS.from_env("disable", nil) == false
      assert TLS.from_env("disable", "") == false
    end

    test "refuses to disable encryption and name a CA certificate at once" do
      assert_raise ArgumentError, ~r/contradict each other/, fn ->
        TLS.from_env("disable", @ca)
      end
    end

    test "refuses an unknown mode and names the accepted ones" do
      assert_raise ArgumentError, ~r/one of: disable, verify; got "require"/, fn ->
        TLS.from_env("require", nil)
      end
    end
  end
end
