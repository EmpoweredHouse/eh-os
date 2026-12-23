defmodule Ehos.CrashArgumentsTest do
  # #2843: a console page that stops in an event would write what the person typed into the logs.
  # Not async: a log captured here could hold another test's stopped process.
  use EhosWeb.ConnCase, async: false

  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest

  alias Ehos.CrashArguments

  # A page whose form reaches no clause, and whose click raises, as a decision that raises would.
  defmodule Page do
    use Phoenix.LiveView

    def render(assigns) do
      ~H"""
      <form id="code-form" phx-submit="save"><input name="code" /></form>
      <button id="pick" phx-click="pick" phx-value-code="typed-in-a-value">Pick</button>
      """
    end

    def mount(_params, _session, socket), do: {:ok, socket}

    def handle_event("save", %{"code" => "never"}, socket), do: {:noreply, socket}

    def handle_event("pick", %{"code" => _code}, _socket),
      do: raise(ArgumentError, "the decision raised")
  end

  # A process that is not a page, stopped in a call that no clause matches.
  defmodule Server do
    use GenServer

    def init(state), do: {:ok, state}
    def handle_call({:check, "never"}, _from, state), do: {:reply, :ok, state}
  end

  defp log_of_stop(stop) do
    Process.flag(:trap_exit, true)

    capture_log(fn ->
      catch_exit(stop.())
      assert_receive {:EXIT, _pid, _reason}
      # Each report is written once the process has stopped; a call that waits for the logger
      # lets them through.
      Logger.flush()
    end)
  end

  test "a page that stops in its form's event logs where it stopped, and nothing typed",
       %{conn: conn} do
    {:ok, view, _html} = live_isolated(conn, Page)

    log =
      log_of_stop(fn -> view |> element("#code-form") |> render_submit(%{"code" => "481516"}) end)

    assert log =~ "no function clause matching in Ehos.CrashArgumentsTest.Page.handle_event/3"
    assert log =~ "\"save\""
    refute log =~ "481516"
  end

  # LiveView writes the last event with `:filter_parameters`, whose "value" hides the click's.
  test "a page that raises in a click's event logs no value the click carried", %{conn: conn} do
    {:ok, view, _html} = live_isolated(conn, Page)

    log = log_of_stop(fn -> view |> element("#pick") |> render_click() end)

    assert log =~ "the decision raised"
    assert log =~ "\"pick\""
    refute log =~ "typed-in-a-value"
  end

  test "any process that stops in a call logs the call's arity in its stack, not its arguments" do
    {:ok, server} = GenServer.start_link(Server, %{})

    log = log_of_stop(fn -> GenServer.call(server, {:check, "a-typed-secret"}) end)

    # The last message of a process that is no page stays, as LiveView hides only its own.
    assert log =~
             ~r"crash_arguments_test\.exs:\d+: Ehos\.CrashArgumentsTest\.Server\.handle_call/3\n"

    refute log =~ "handle_call({:check"
  end

  test "a frame whose arguments are no proper list is walked as any other term" do
    frame = {Some, :call, [:a | :b], [file: ~c"a.ex", line: 1]}
    event = %{level: :error, msg: {:report, %{label: :any, reason: frame}}, meta: %{}}

    assert CrashArguments.filter(event, []) == event
  end

  test "a frame of a fun keeps its arity and its file and line, not its arguments or error_info" do
    fun = fn _code -> :ok end
    frame = {fun, ["481516"], [file: ~c"a.ex", line: 1, error_info: %{cause: "481516"}]}
    event = %{level: :error, msg: {:report, %{label: :any, reason: frame}}, meta: %{}}

    assert CrashArguments.filter(event, []) ==
             %{
               event
               | msg: {:report, %{label: :any, reason: {fun, 1, [file: ~c"a.ex", line: 1]}}}
             }
  end

  test "a frame with an arity keeps its file and line, not its error_info" do
    frame = {Some, :call, 1, [file: ~c"a.ex", line: 1, error_info: %{cause: "481516"}]}
    event = %{level: :error, msg: {:report, %{label: :any, reason: frame}}, meta: %{}}

    assert CrashArguments.filter(event, []) ==
             %{
               event
               | msg:
                   {:report, %{label: :any, reason: {Some, :call, 1, [file: ~c"a.ex", line: 1]}}}
             }
  end

  test "a report it cannot read is written as one line without its values" do
    frame = {Some, :call, ["481516"], [{:file, ~c"a.ex"} | :improper]}
    event = %{level: :error, msg: {:report, %{label: :any, reason: frame}}, meta: %{}}

    assert CrashArguments.filter(event, []) ==
             %{
               event
               | msg:
                   {:string,
                    "A process stopped. EHOS did not write its report: the report could not " <>
                      "be read without the values it holds."}
             }
  end

  test "leaves an event that is no report as it is" do
    assert CrashArguments.filter(%{level: :error, msg: {:string, "a line"}, meta: %{}}, []) ==
             :ignore
  end

  test "is added once, however often EHOS starts" do
    assert CrashArguments.add() == :ok
    assert CrashArguments.add() == :ok

    assert Enum.count(
             :logger.get_primary_config().filters,
             &(elem(&1, 0) == :ehos_crash_arguments)
           ) == 1
  end
end
