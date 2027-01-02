defmodule Ehos.Accounts.SecondFactor.VaultTest do
  # D-257: the key that encrypts the secrets of phones never shows in an error or a process's state.
  use ExUnit.Case, async: true

  alias Ehos.Accounts.SecondFactor.Vault

  @moduletag evidence: "D-257"

  describe "key!/1" do
    test "gives the 32 bytes that Base64 holds, with spaces around it" do
      key = :crypto.strong_rand_bytes(32)

      assert Vault.key!(" #{Base.encode64(key)}\n") == key
    end

    test "is refused when the key is not set" do
      assert_raise ArgumentError, ~r/\ASECOND_FACTOR_KEY is not set/, fn -> Vault.key!(nil) end
    end

    test "is refused for a key of another size or not in Base64, without the value" do
      for encoded <- [Base.encode64(:crypto.strong_rand_bytes(16)), "not Base64 at all"] do
        error = assert_raise ArgumentError, fn -> Vault.key!(encoded) end

        assert error.message =~ "is not 32 bytes in Base64"
        refute error.message =~ encoded
      end
    end
  end

  test "the state of the running vault shows no key" do
    key = Application.fetch_env!(:ehos, Vault)[:key]
    status = inspect(:sys.get_status(Vault), limit: :infinity, printable_limit: :infinity)

    refute status =~ key
    refute status =~ inspect(Base.decode64!(key), limit: :infinity)
  end
end
