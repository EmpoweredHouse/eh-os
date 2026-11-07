defmodule Ehos.OpenBao do
  @moduledoc """
  OpenBao as the tests of what writes, reads and deletes a value meet it (D-99, D-160): stubs of
  `Ehos.Cluster.SecretStoreMock`. HTTP, the login and the paths are `Ehos.Cluster.SecretStoreImpl`'s
  own test's.
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  import ExUnit.Assertions, only: [flunk: 1]

  alias Ehos.Cluster.SecretStoreMock

  @doc """
  A store that logs in, numbers each path's versions from 1, reads `values` (`{path, version}` to
  value) and deletes anything. The test's process receives `{:openbao, :session}`,
  `{:openbao, :write, path, value}`, `{:openbao, :read, path, version}` and
  `{:openbao, :delete, path}` for each call made from it or from a process that may use its mocks.
  """
  @spec stub_openbao(%{{String.t(), pos_integer()} => String.t()}) :: :ok
  def stub_openbao(values \\ %{}) do
    test = self()
    {:ok, versions} = Agent.start_link(fn -> %{} end)

    Hammox.stub(SecretStoreMock, :session, fn ->
      send(test, {:openbao, :session})
      {:ok, Req.new()}
    end)

    Hammox.stub(SecretStoreMock, :write, fn _session, path, value ->
      send(test, {:openbao, :write, path, value})
      {:ok, next_version(versions, path)}
    end)

    Hammox.stub(SecretStoreMock, :read, fn _session, path, version ->
      send(test, {:openbao, :read, path, version})

      case Map.fetch(values, {path, version}) do
        {:ok, value} -> {:ok, value}
        :error -> {:error, :not_found}
      end
    end)

    Hammox.stub(SecretStoreMock, :delete, fn _session, path ->
      send(test, {:openbao, :delete, path})
      :ok
    end)

    :ok
  end

  @doc "A store that cannot be reached: no login."
  @spec stub_openbao_unavailable() :: :ok
  def stub_openbao_unavailable do
    Hammox.stub(SecretStoreMock, :session, fn -> {:error, :unavailable} end)
    :ok
  end

  # Its stubs fail the test by design, which is what dialyzer's no_return would report.
  @dialyzer {:no_return, stub_openbao_unasked: 0}
  @doc "A store the test must not reach: any call fails the test."
  @spec stub_openbao_unasked() :: :ok
  def stub_openbao_unasked do
    Hammox.stub(SecretStoreMock, :session, fn -> flunk("OpenBao was asked") end)
    :ok
  end

  @doc """
  The settings with OpenBao at `url`, logged in to as `role` with the token in `token_file` and,
  where it is given, a certificate held to `ca_file` (D-160): what `Ehos.Cluster.SecretStoreImpl`
  reaches. By default the tests' own, `https://openbao.test:8200`.
  """
  @spec stub_openbao_settings(keyword()) :: :ok
  def stub_openbao_settings(given \\ []) do
    openbao =
      Map.merge(
        %{
          url: "https://openbao.test:8200",
          role: "ehos-governance",
          ca_file: nil,
          token_file: Path.expand("secrets-token", __DIR__)
        },
        Map.new(given)
      )

    Hammox.stub(Ehos.Cluster.SecretStoreSettingsMock, :openbao, fn -> openbao end)
    :ok
  end

  @doc """
  The cluster's own OpenBao, reached through a port forward, its certificate verified for
  `hostname`, the name of its service: `Ehos.Cluster.SecretStoreImpl`, given the name at login.
  """
  @spec stub_openbao_at(String.t()) :: :ok
  def stub_openbao_at(hostname) do
    alias Ehos.Cluster.SecretStoreImpl

    Hammox.stub(SecretStoreMock, :session, fn -> SecretStoreImpl.session(hostname: hostname) end)
    Hammox.stub(SecretStoreMock, :write, &SecretStoreImpl.write/3)
    Hammox.stub(SecretStoreMock, :read, &SecretStoreImpl.read/3)
    Hammox.stub(SecretStoreMock, :delete, &SecretStoreImpl.delete/2)
    :ok
  end

  defp next_version(versions, path) do
    Agent.get_and_update(versions, fn known ->
      version = Map.get(known, path, 0) + 1
      {version, Map.put(known, path, version)}
    end)
  end
end
