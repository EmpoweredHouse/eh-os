defmodule Ehos.Audit.NewerDatabaseLogTest do
  # #1640: while an upgrade rolls out, a console page that a pod of the release before refuses
  # stops, and its report would write the page's last event, with the form's fields, to the logs.
  # Not async: a log captured here could hold another test's page stopped by the refusal.
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias Ehos.Audit.{NewerDatabase, NewerDatabaseLog}

  # A process that keeps what a page keeps, and raises what a decision raises.
  defmodule Page do
    use GenServer

    def init(state), do: {:ok, state}

    def handle_call({:invite, _params}, _from, _state), do: raise(NewerDatabase)
    def handle_call({:other, _params}, _from, _state), do: raise(ArgumentError, "another")
  end

  defp stop_with(message) do
    Process.flag(:trap_exit, true)
    {:ok, page} = GenServer.start_link(Page, %{invitee: "invitee@example.com"})
    catch_exit(GenServer.call(page, message))
    assert_receive {:EXIT, ^page, _reason}
  end

  test "a page stopped by the refusal is logged as one line, without its event or state" do
    log = capture_log(fn -> stop_with({:invite, %{"email" => "typed@example.com"}}) end)

    assert log =~ "A console page stopped: an upgrade of EHOS is in progress"
    refute log =~ "typed@example.com"
    refute log =~ "invitee@example.com"
  end

  test "a page stopped for any other reason is logged as it was" do
    log = capture_log(fn -> stop_with({:other, %{"email" => "typed@example.com"}}) end)

    assert log =~ "typed@example.com"
    refute log =~ "an upgrade of EHOS is in progress"
  end

  test "a refused request of the API, logged with its crash reason, is left alone" do
    # Bandit logs it so; its line holds no form.
    refused = %{
      level: :error,
      msg: {:string, "** (Ehos.Audit.NewerDatabase) …"},
      meta: %{crash_reason: {%NewerDatabase{}, []}}
    }

    assert NewerDatabaseLog.filter(refused, []) == :ignore
  end

  test "is added once, however often EHOS starts" do
    assert NewerDatabaseLog.add() == :ok
    assert NewerDatabaseLog.add() == :ok

    assert Enum.count(
             :logger.get_primary_config().filters,
             &(elem(&1, 0) == :ehos_newer_database)
           ) ==
             1
  end
end
