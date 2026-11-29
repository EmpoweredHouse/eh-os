defmodule Ehos.Operator.Nats.JetStreamTest do
  # D-206 (#1954): the operator's user of an environment's account, issued for one pass, may only
  # call the JetStream API, and its connection is closed whatever the pass does.
  use ExUnit.Case, async: true

  import Hammox

  alias Ehos.NatsJwt
  alias Ehos.Operator.Nats.{ConnectorMock, JetStream, Keys}

  @moduletag evidence: "D-206"

  @now ~U[2026-11-28 12:00:00Z]

  setup :verify_on_exit!

  setup do
    %{cert: ca} = :public_key.pkix_test_root_cert(~c"EHOS test CA", [])
    %{account: Keys.account(Keys.new(), "uid-1"), ca: ca, settings: Ehos.NatsSettings.settings()}
  end

  test "connects as a user that may only call the JetStream API and take its own replies, for 5 minutes",
       c do
    connection = expect_connect()
    expect(ConnectorMock, :close, fn ^connection -> :ok end)

    assert JetStream.as_account(
             c.settings,
             c.ca,
             c.account,
             @now,
             "ehos-streams",
             fn ^connection ->
               :done
             end
           ) == :done

    assert_received {:connected_as, jwt}
    assert {:ok, claims} = NatsJwt.verify(jwt)
    assert claims["nats"]["pub"] == %{"allow" => ["$JS.API.>"]}
    assert claims["nats"]["sub"] == %{"allow" => ["_INBOX.#{claims["sub"]}.>"]}
    assert_received {:inbox, inbox}
    assert inbox == "_INBOX.#{claims["sub"]}."
    assert claims["exp"] == DateTime.to_unix(DateTime.add(@now, 5, :minute))
  end

  # #1954's review: a pass that raises leaves no connection open until its user expires.
  test "closes the connection when the pass raises", c do
    connection = expect_connect()
    expect(ConnectorMock, :close, fn ^connection -> :ok end)

    assert_raise RuntimeError, fn ->
      JetStream.as_account(c.settings, c.ca, c.account, @now, "ehos-streams", fn _connection ->
        raise "a reply of another shape"
      end)
    end
  end

  defp expect_connect do
    connection = spawn(fn -> Process.sleep(:infinity) end)
    test = self()

    expect(ConnectorMock, :connect, fn settings ->
      send(test, {:connected_as, settings.jwt})
      send(test, {:inbox, settings.inbox_prefix})
      {:ok, connection}
    end)

    connection
  end
end
