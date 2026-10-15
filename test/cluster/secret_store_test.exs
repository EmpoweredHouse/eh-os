defmodule Ehos.Cluster.SecretStoreClusterTest do
  # #503: the client the governance plane writes with and the operator reads with
  # (`Ehos.Cluster.SecretStore`), against the cluster's OpenBao (D-99): each role logs in with a
  # token for OpenBao's audience, as the projected token the chart mounts is one; the governance
  # plane's writes a version and deletes, and is refused reading; the operator's reads the version
  # asked for. Through a port forward, verifying OpenBao's certificate for its service's name.
  use Ehos.ClusterCase, async: false

  alias Ehos.Cluster.SecretStore

  @moduletag :tmp_dir
  @openbao "ehos-openbao"

  setup_all do
    previous = Application.get_env(:ehos, SecretStore)
    on_exit(fn -> Application.put_env(:ehos, SecretStore, previous) end)
    :ok
  end

  # As `account` would, from a pod whose mounted token is one `kubectl create token` makes here.
  defp as(account, dir, port, fun) do
    token = Path.join(dir, "#{account}.token")
    File.write!(token, token!(account))

    Application.put_env(:ehos, SecretStore,
      url: "https://127.0.0.1:#{port}",
      role: "ehos-#{account}",
      ca_file: ca!(dir),
      token_file: token,
      req_options: [connect_options: [hostname: "#{@openbao}.#{namespace()}.svc"]]
    )

    fun.()
  end

  defp token!(account) do
    kubectl!([
      "-n",
      namespace(),
      "create",
      "token",
      "ehos-#{account}",
      "--duration",
      "10m",
      "--audience",
      @openbao
    ])
    |> last_line()
  end

  defp ca!(dir) do
    path = Path.join(dir, "openbao-ca.crt")

    unless File.exists?(path) do
      kubectl!([
        "-n",
        namespace(),
        "get",
        "secret",
        "#{@openbao}-ca",
        "-o",
        ~s|jsonpath={.data.ca\\.crt}|
      ])
      |> last_line()
      |> Base.decode64!()
      |> then(&File.write!(path, &1))
    end

    path
  end

  test "the governance plane's role writes versions and deletes, and only the operator's reads them",
       %{tmp_dir: dir} do
    path =
      SecretStore.environment_path(
        "cluster-test-#{System.unique_integer([:positive])}",
        "ledger",
        "smtp_password"
      )

    with_port_forward(namespace(), "service/#{@openbao}", 8200, fn port ->
      try do
        assert {:ok, first} =
                 as("governance", dir, port, fn -> SecretStore.write(path, "first") end)

        assert {:ok, second} =
                 as("governance", dir, port, fn -> SecretStore.write(path, "second") end)

        assert second == first + 1

        # The governance plane cannot read what it wrote (D-99).
        assert {:error, :unavailable} =
                 as("governance", dir, port, fn -> SecretStore.read(path, first) end)

        # The operator reads each version, the earlier one kept through the later (FM-25).
        assert {:ok, "first"} = as("operator", dir, port, fn -> SecretStore.read(path, first) end)

        assert {:ok, "second"} =
                 as("operator", dir, port, fn -> SecretStore.read(path, second) end)

        assert {:error, :unavailable} =
                 as("operator", dir, port, fn -> SecretStore.write(path, "x") end)
      after
        assert :ok = as("governance", dir, port, fn -> SecretStore.delete(path) end)
      end

      assert {:error, :not_found} = as("operator", dir, port, fn -> SecretStore.read(path, 1) end)
    end)
  end
end
