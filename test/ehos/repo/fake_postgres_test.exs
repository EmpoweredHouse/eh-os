defmodule Ehos.Repo.FakePostgresTest do
  # A Postgrex connection to the impostor of Ehos.FakePostgres: at :require the login is refused
  # before any password leaves, at :prefer the impostor gets it. The :prefer half shows that the
  # impostor can take a password, so that a refusal at :require comes from the setting. Postgrex's
  # default is :prefer: a connection that drops the setting fails the :require half.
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

    test "sends no md5 digest of the password to a server that asks for one, and ends the session" do
      server = Ehos.FakePostgres.start!(:md5)

      assert received(server, :require) == [startup(), :terminate]
    end

    test "ends the session with a server that signs it in without any exchange" do
      server = Ehos.FakePostgres.start!(:trust)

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

    test "sends an md5 digest of the password to a server that asks for one" do
      server = Ehos.FakePostgres.start!(:md5)

      # PostgreSQL's md5 answer: md5 of the password and the user, then of that and the salt.
      inner = Base.encode16(:erlang.md5(@password <> "ehos"), case: :lower)
      digest = "md5" <> Base.encode16(:erlang.md5(inner <> "salt"), case: :lower)

      assert received(server, :prefer) == [startup(), {:password, digest}]
    end

    test "sends its first query to a server that signs it in without any exchange" do
      server = Ehos.FakePostgres.start!(:trust)

      startup = startup()

      assert [^startup, {:message, type, _query}] = received(server, :prefer)
      assert type in [?Q, ?P]
    end

    test "chooses SCRAM-SHA-256 without channel binding when the server offers no binding" do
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
  # test has its answer before that. Postgrex stops before the test ends, so that it logs its
  # failure inside the test's captured log, or not at all.
  defp received(server, channel_binding) do
    start_supervised!(
      Supervisor.child_spec(
        {Postgrex,
         hostname: "localhost",
         port: server.port,
         username: "ehos",
         password: @password,
         database: "ehos",
         ssl: [cacerts: server.cacerts],
         channel_binding: channel_binding,
         pool_size: 1},
        id: :postgrex
      )
    )

    assert_receive {Ehos.FakePostgres, :connection, received}, 5_000
    stop_supervised!(:postgrex)
    received
  end

  defp startup, do: {:startup, %{"user" => "ehos", "database" => "ehos"}}
end
