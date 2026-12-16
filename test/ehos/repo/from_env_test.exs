defmodule Ehos.Repo.FromEnvTest do
  # The governance plane's Repo, with the options config/runtime.exs builds from its environment,
  # pointed at the impostor of Ehos.FakePostgres (D-240). At require, the impostor gets no
  # password; at prefer it gets it, so the refusal at require comes from the value that reaches
  # Postgrex. A Repo that drops the value gets Postgrex's default, prefer, and fails the first half.
  use ExUnit.Case, async: true

  @moduletag evidence: "D-240"
  # Postgrex logs each refused connection; the messages the impostor received are the evidence.
  @moduletag :capture_log
  @moduletag :tmp_dir

  @password "correct-horse-battery-staple"

  describe "the options config/runtime.exs gives the Repo" do
    test "require channel binding over verified TLS when only the URL is set" do
      env = %{"DATABASE_URL" => "ecto://ehos:secret@db.example/ehos"}

      assert Ehos.Repo.from_env!(env) == [
               url: "ecto://ehos:secret@db.example/ehos",
               ssl: true,
               channel_binding: :require,
               pool_size: 10,
               socket_options: []
             ]
    end

    test "take the CA, the channel binding, the pool's size and IPv6 from their variables" do
      env = %{
        "DATABASE_URL" => "ecto://ehos:secret@db.example/ehos",
        "DATABASE_CA_CERT_FILE" => "/etc/ehos/database-ca/ca.crt",
        "DATABASE_CHANNEL_BINDING" => "prefer",
        "POOL_SIZE" => "4",
        "ECTO_IPV6" => "true"
      }

      assert Ehos.Repo.from_env!(env) == [
               url: "ecto://ehos:secret@db.example/ehos",
               ssl: [cacertfile: "/etc/ehos/database-ca/ca.crt"],
               channel_binding: :prefer,
               pool_size: 4,
               socket_options: [:inet6]
             ]
    end

    test "connect without TLS and without channel binding when both are disabled" do
      env = %{
        "DATABASE_URL" => "ecto://ehos:secret@db.example/ehos",
        "DATABASE_TLS" => "disable",
        "DATABASE_CHANNEL_BINDING" => "disable"
      }

      assert Keyword.take(Ehos.Repo.from_env!(env), [:ssl, :channel_binding]) ==
               [ssl: false, channel_binding: :disable]
    end

    test "are refused when TLS is disabled and channel binding is not" do
      for binding <- [nil, "require", "prefer"] do
        env =
          %{"DATABASE_URL" => "ecto://ehos:secret@db.example/ehos", "DATABASE_TLS" => "disable"}
          |> with_channel_binding(binding)

        assert_raise ArgumentError,
                     "DATABASE_TLS=disable leaves no TLS channel to bind the login to. " <>
                       "Set DATABASE_CHANNEL_BINDING=disable, or turn TLS on.",
                     fn -> Ehos.ProcessEnvironment.read!(fn -> Ehos.Repo.from_env!(env) end) end
      end
    end

    test "are refused, by the variable's name, for a channel binding EHOS does not know" do
      env = %{
        "DATABASE_URL" => "ecto://ehos:secret@db.example/ehos",
        "DATABASE_CHANNEL_BINDING" => "always"
      }

      assert_raise ArgumentError,
                   ~r/\ADATABASE_CHANNEL_BINDING is not require, prefer or disable/,
                   fn ->
                     Ehos.ProcessEnvironment.read!(fn -> Ehos.Repo.from_env!(env) end)
                   end
    end
  end

  describe "the Repo started with those options, against an impostor database" do
    test "sends no password at require to a server that asks for it in clear", %{tmp_dir: dir} do
      server = Ehos.FakePostgres.start!(:cleartext)

      assert received(server, dir, "require") == [startup(), :terminate]
    end

    test "sends no password when the channel binding is unset", %{tmp_dir: dir} do
      server = Ehos.FakePostgres.start!(:cleartext)

      assert received(server, dir, nil) == [startup(), :terminate]
    end

    test "ends the session at require with a server that offers no channel binding", %{
      tmp_dir: dir
    } do
      server = Ehos.FakePostgres.start!(:scram)

      assert received(server, dir, "require") == [startup(), :terminate]
    end

    test "sends the password at prefer to a server that asks for it in clear", %{tmp_dir: dir} do
      server = Ehos.FakePostgres.start!(:cleartext)

      assert received(server, dir, "prefer") == [startup(), {:password, @password}]
    end
  end

  # The Repo's first connection, as Ehos.Repo.FakePostgresTest reads Postgrex's: the impostor
  # trusted through the CA file the chart would mount. The Repo runs on its own pool, not the
  # tests' sandbox, and stops before the test ends so that it logs inside the captured log.
  defp received(server, dir, channel_binding) do
    ca_file = Path.join(dir, "ca.crt")

    File.write!(
      ca_file,
      :public_key.pem_encode(Enum.map(server.cacerts, &{:Certificate, &1, :not_encrypted}))
    )

    env =
      %{
        "DATABASE_URL" => "ecto://ehos:#{@password}@localhost:#{server.port}/ehos",
        "DATABASE_CA_CERT_FILE" => ca_file
      }
      |> with_channel_binding(channel_binding)

    options =
      Keyword.merge(Ehos.Repo.from_env!(env),
        name: nil,
        pool: DBConnection.ConnectionPool,
        pool_size: 1
      )

    start_supervised!(Supervisor.child_spec({Ehos.Repo, options}, id: :repo))

    assert_receive {Ehos.FakePostgres, :connection, received}, 5_000
    stop_supervised!(:repo)
    received
  end

  defp with_channel_binding(env, nil), do: env
  defp with_channel_binding(env, value), do: Map.put(env, "DATABASE_CHANNEL_BINDING", value)

  defp startup, do: {:startup, %{"user" => "ehos", "database" => "ehos"}}
end
