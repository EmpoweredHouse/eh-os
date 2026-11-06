defmodule Ehos.Credentials.KeysStartTest do
  # It replaces the node's key set, which every other test signs with.
  use ExUnit.Case, async: false

  alias Ehos.Credentials.Keys

  @moduletag evidence: "D-33"
  @moduletag :tmp_dir

  setup do
    keys = Keys.get()
    on_exit(fn -> :ok = Keys.put(keys) end)
  end

  test "the governance plane starts with the keys of the chart's directory", c do
    pem = Keys.to_pem(Keys.generate().current)
    File.write!(Path.join(c.tmp_dir, "current.pem"), pem)

    assert Keys.start_link(keys: {:directory, c.tmp_dir}) == :ignore
    assert Keys.to_pem(Keys.get().current) == pem
  end

  test "the governance plane does not start without a key to sign with", c do
    assert_raise ArgumentError, ~r/cannot load the signing keys: .*current.pem is missing/, fn ->
      Keys.start_link(keys: {:directory, c.tmp_dir})
    end

    assert_raise ArgumentError, ~r/SIGNING_KEYS_DIR is not set/, fn ->
      Keys.start_link(keys: {:directory, nil})
    end
  end
end
