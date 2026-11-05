defmodule Ehos.SignIn.RefreshStoreLimitsTest do
  # D-113: with the installation's limit longer than the terminal's, each client's rows are pruned
  # by its own.
  use Ehos.DataCase, async: true

  alias Attesto.RefreshToken
  alias Attesto.Secret
  alias Ehos.SignIn.{Client, RefreshStore, SettingsMock}

  @moduletag evidence: "D-113"

  setup do
    mock_workload_limits(%{absolute: 30 * 86_400, idle: 86_400})
    :ok
  end

  defp issue(client_id, days_ago) do
    {:ok, issued} =
      RefreshToken.issue(
        RefreshStore,
        %{
          subject: Ecto.UUID.generate(),
          client_id: client_id,
          scope: ["openid"],
          auth_time: System.os_time(:second),
          claims: %{"granted" => ["ledger/production"]}
        },
        ttl: 1,
        now: System.os_time(:second) - days_ago * 86_400
      )

    issued
  end

  test "pruning keeps a page's rows for the installation's limit, and the terminal's for seven days" do
    page = issue("ledger/production", 8)
    old_page = issue("ledger/production", 31)
    terminal = issue(Client.terminal_id(), 8)

    assert RefreshStore.prune() == :ok
    assert {:ok, _entry} = RefreshStore.get(Secret.hash(page.token))
    assert RefreshStore.get(Secret.hash(old_page.token)) == :error
    assert RefreshStore.get(Secret.hash(terminal.token)) == :error
  end

  defp mock_workload_limits(limits),
    do: Hammox.stub(SettingsMock, :workload_limits, fn -> limits end)
end
