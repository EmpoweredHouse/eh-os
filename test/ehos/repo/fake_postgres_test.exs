defmodule Ehos.Repo.FakePostgresTest do
  # A Postgrex connection to the impostor of Ehos.FakePostgres: at :require the login is refused
  # before any password leaves, at :prefer the impostor gets it. The second half fails if the value
  # stops reaching the driver, which is what each connection of EHOS is later tested with.
  use ExUnit.Case, async: true

  @moduletag evidence: "D-240"
  # Postgrex logs each refused connection; the messages the impostor received are the evidence.
  @moduletag :capture_log

  @password "correct horse battery staple"

  describe "a Postgrex connection at :require" do
    test "sends no password to a server that asks for it in clear, and ends the session" do
      server = Ehos.FakePostgres.start!(:cleartext)

      assert received(server, :require) == [startup(), :terminate]
    end

    test "ends the session with a server that offers SCRAM-SHA-256 without channel binding" do
      server = Ehos.FakePostgres.start!(:scram)

      assert received(server, :require) == [startup(), :terminate]
    end

    test "sends nothing after its startup message to a server that closes" do
      server = Ehos.FakePostgres.start!(:close)

      assert received(server, :require) == [startup()]
    end
  end

  describe "a Postgrex connection at :prefer" do
    test "sends the password in clear to a server that asks for it" do
      server = Ehos.FakePostgres.start!(:cleartext)

      assert received(server, :prefer) == [startup(), {:password, @password}]
    end

    test "signs in with SCRAM-SHA-256 without channel binding when the server offers no binding" do
      server = Ehos.FakePostgres.start!(:scram)

      startup = startup()

      assert [^startup, {:sasl_initial_response, "SCRAM-SHA-256", "y,,n=," <> _nonce}] =
               received(server, :prefer)
    end

    test "sends nothing after its startup message to a server that closes" do
      server = Ehos.FakePostgres.start!(:close)

      assert received(server, :prefer) == [startup()]
    end
  end

  # The first connection's messages: Postgrex retries after a backoff of a second or more, and the
  # test has its answer before that.
  defp received(server, channel_binding) do
    start_supervised!(
      {Postgrex,
       hostname: "localhost",
       port: server.port,
       username: "ehos",
       password: @password,
       database: "ehos",
       ssl: [cacerts: server.cacerts],
       channel_binding: channel_binding,
       pool_size: 1}
    )

    assert_receive {Ehos.FakePostgres, :connection, received}, 5_000
    received
  end

  defp startup, do: {:startup, %{"user" => "ehos", "database" => "ehos"}}
end
