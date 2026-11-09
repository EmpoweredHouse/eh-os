defmodule Ehos.LogStore do
  @moduledoc """
  The log store as the tests of what reads and follows the logs meet it (D-94, D-160): stubs of
  `Ehos.Telemetry.StoreMock`, and of the settings `Ehos.Telemetry.SettingsMock` gives a tail: where
  the store is, the tail's timings and the API's heartbeat. HTTP, the tenant's headers, the form and the bounds are
  `Ehos.Telemetry.StoreImpl`'s own test's.
  """

  # Test support may reach into anything it sets up for a test.
  use Boundary, top_level?: true, check: [out: false]

  import ExUnit.Assertions, only: [flunk: 1]

  alias Ehos.Telemetry.{SettingsMock, StoreImpl, StoreMock}

  # The tests' own store, and a password of theirs.
  @url "http://store.test:9428"
  @password_file Path.expand("telemetry-store-password", __DIR__)

  @doc """
  The telemetry's settings with the store at `url`, a store of the test's own, read with the
  tests' password (D-160): what `Ehos.Telemetry.StoreImpl` reaches.
  """
  @spec stub_store_at(String.t()) :: :ok
  def stub_store_at(url \\ @url) do
    Hammox.stub(SettingsMock, :store, fn -> %{url: url, password_file: @password_file} end)
    :ok
  end

  @doc """
  The telemetry's settings with a tail of `lasts` milliseconds that asks again every `check_every`
  and gives the store `answer_within` to begin its answer (D-160). A test stubs them before it
  follows: a follower keeps the timings it started with.
  """
  @spec stub_timings(pos_integer(), pos_integer(), pos_integer()) :: :ok
  def stub_timings(lasts, check_every, answer_within) do
    Hammox.stub(SettingsMock, :timings, fn ->
      %{lasts: lasts, check_every: check_every, answer_within: answer_within}
    end)

    :ok
  end

  @doc "The telemetry's settings with the API's tail sending a heartbeat `every` milliseconds."
  @spec stub_heartbeat(pos_integer()) :: :ok
  def stub_heartbeat(every) do
    Hammox.stub(SettingsMock, :heartbeat, fn -> every end)
    :ok
  end

  @doc """
  A store that answers every reading with `lines`, newest first, read whole or `:cut` at its bound,
  and every tail with `lines` before it ends its reply. The test's process receives
  `{:log_store, :query, tenant, stream, logsql}` and
  `{:log_store, :tail, tenant, stream, logsql, start_offset}` for each call, whatever process made
  it.
  """
  @spec stub_log_store([map()], :whole | :cut) :: :ok
  def stub_log_store(lines, read \\ :whole) do
    test = self()

    stub_store_at()

    Hammox.stub(StoreMock, :query, fn tenant, stream, logsql ->
      send(test, {:log_store, :query, tenant, stream, logsql})
      {:ok, lines, read}
    end)

    # The tail is the implementation's own, given a reply that ends at once: what the follower
    # reads of it is a real response's messages.
    body = Enum.map_join(lines, "\n", &Jason.encode!/1)

    Hammox.stub(StoreMock, :tail, fn tenant, stream, logsql, start_offset ->
      send(test, {:log_store, :tail, tenant, stream, logsql, start_offset})

      StoreImpl.tail(tenant, stream, logsql, start_offset,
        plug: &Plug.Conn.send_resp(&1, 200, body)
      )
    end)

    stub_tail_reading()
  end

  @doc "A store that does not answer, a reading or a tail."
  @spec stub_log_store_unavailable() :: :ok
  def stub_log_store_unavailable do
    Hammox.stub(StoreMock, :query, fn _tenant, _stream, _logsql -> {:error, :unavailable} end)

    Hammox.stub(StoreMock, :tail, fn _tenant, _stream, _logsql, _start_offset ->
      {:error, :unavailable}
    end)

    :ok
  end

  # Its stubs fail the test by design, which is what dialyzer's no_return would report.
  @dialyzer {:no_return, stub_log_store_unasked: 0}
  @doc "A store the test must not reach: any call fails the test."
  @spec stub_log_store_unasked() :: :ok
  def stub_log_store_unasked do
    Hammox.stub(StoreMock, :query, fn _tenant, _stream, _logsql ->
      flunk("the log store was asked")
    end)

    Hammox.stub(StoreMock, :tail, fn _tenant, _stream, _logsql, _start_offset ->
      flunk("the log store was asked")
    end)

    :ok
  end

  @doc """
  The store at the address the test gives `stub_store_at/1`, over HTTP:
  `Ehos.Telemetry.StoreImpl` itself, for a store of the test's own that holds a tail open
  (`Ehos.TailingStore`), or one that is not there.
  """
  @spec stub_log_store_over_http() :: :ok
  def stub_log_store_over_http do
    Hammox.stub(StoreMock, :query, &StoreImpl.query/3)
    Hammox.stub(StoreMock, :tail, &StoreImpl.tail/4)
    stub_tail_reading()
  end

  # A tail the implementation opened is read and cancelled by the implementation.
  defp stub_tail_reading do
    Hammox.stub(StoreMock, :read_tail, &StoreImpl.read_tail/2)
    Hammox.stub(StoreMock, :cancel_tail, &StoreImpl.cancel_tail/1)
    :ok
  end
end
