defmodule Ehos.Credentials.KeysStartTest do
  # It replaces the node's key set, which every other test signs with.
  use ExUnit.Case, async: false

  alias Ehos.Credentials.Keys

  @moduletag evidence: "D-33"
  @moduletag :tmp_dir

  setup do
    keys = Keys.get()
    config = Application.fetch_env!(:ehos, Ehos.Credentials)

    on_exit(fn ->
      :ok = Keys.put(keys)
      Application.put_env(:ehos, Ehos.Credentials, config)
    end)

    %{config: config}
  end

  test "the governance plane starts with the keys of the chart's directory", c do
    pem = Keys.to_pem(Keys.generate().current)
    File.write!(Path.join(c.tmp_dir, "current.pem"), pem)

    Application.put_env(
      :ehos,
      Ehos.Credentials,
      Keyword.put(c.config, :keys, {:directory, c.tmp_dir})
    )

    assert Keys.start_link([]) == :ignore
    assert Keys.to_pem(Keys.get().current) == pem
  end

  test "the governance plane does not start without a key to sign with", c do
    Application.put_env(
      :ehos,
      Ehos.Credentials,
      Keyword.put(c.config, :keys, {:directory, c.tmp_dir})
    )

    assert_raise ArgumentError, ~r/cannot load the signing keys: .*current.pem is missing/, fn ->
      Keys.start_link([])
    end

    Application.put_env(:ehos, Ehos.Credentials, Keyword.put(c.config, :keys, {:directory, nil}))
    assert_raise ArgumentError, ~r/SIGNING_KEYS_DIR is not set/, fn -> Keys.start_link([]) end
  end
end
