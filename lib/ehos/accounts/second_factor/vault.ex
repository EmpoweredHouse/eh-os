defmodule Ehos.Accounts.SecondFactor.Vault do
  @moduledoc """
  Encrypts and decrypts the secret of a phone with the key of the second factor (D-257): AES-256
  in GCM mode, which refuses a value that was changed. The key is its own, not the one that signs
  sessions, so a rotation of that one ends no factor.

  In the cluster the key is `SECOND_FACTOR_KEY`, 32 random bytes in Base64, from a Secret the chart
  makes once and keeps. In development and in tests it is fixed in the configuration. The
  governance plane does not start without a valid key; a release command such as `bin/migrate`
  needs none, and one that reads a secret starts the vault itself (`while_started/1`).
  """

  use Cloak.Vault, otp_app: :ehos

  @key_bytes 32

  # The key leaves the state, so a hot code upgrade, which calls this again with it, would fail to
  # start the vault: EHOS upgrades by starting new pods instead.
  @impl GenServer
  def init(config) do
    key = key!(Keyword.get(config, :key))

    {:ok,
     config
     |> Keyword.delete(:key)
     |> Keyword.put(:ciphers,
       default: {Cloak.Ciphers.AES.GCM, tag: "AES.GCM.V1", key: key, iv_length: 12}
     )}
  end

  # The state holds the key: a crash report or `:sys.get_status/1` shows it redacted.
  @impl GenServer
  def format_status(status), do: Map.update(status, :state, :redacted, fn _state -> :redacted end)

  @doc """
  What `fun` returns, run while the vault is started: the one that runs, or, where no server does,
  as in a release command, one started for `fun` and stopped after it. With no vault started, a
  query of a secret raises. Raises as `key!/1` does when the configured key is not one.
  """
  @spec while_started((-> result)) :: result when result: var
  def while_started(fun) do
    if Process.whereis(__MODULE__), do: fun.(), else: started_for(fun)
  end

  # The key is checked here first: a vault that fails to start would end its caller with an exit.
  defp started_for(fun) do
    _key = :ehos |> Application.fetch_env!(__MODULE__) |> Keyword.get(:key) |> key!()
    {:ok, vault} = start_link()

    try do
      fun.()
    after
      GenServer.stop(vault)
    end
  end

  @doc """
  The key that `encoded`, Base64 of #{@key_bytes} bytes, holds. Raises `ArgumentError` for one that
  is missing or of another size, with a message that does not hold the value.
  """
  @spec key!(term()) :: binary()
  def key!(nil),
    do:
      raise(
        ArgumentError,
        "SECOND_FACTOR_KEY is not set: the key that encrypts the secrets of second factors (D-257)"
      )

  def key!(encoded) when is_binary(encoded) do
    case Base.decode64(String.trim(encoded)) do
      {:ok, key} when byte_size(key) == @key_bytes ->
        key

      _other ->
        raise ArgumentError,
              "SECOND_FACTOR_KEY is not #{@key_bytes} bytes in Base64: the key that encrypts " <>
                "the secrets of second factors (D-257)"
    end
  end
end
