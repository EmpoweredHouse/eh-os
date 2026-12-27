defmodule Ehos.ReleaseSecondFactorKeyTest do
  # D-257, #2889: the command is made for `ehosctl` to ask whether the key of second factors reads
  # the phones in the database, before and after it puts a key back. The one line it prints is a
  # contract, so it is compared whole here. Not async: a test stops the vault every other test shares.
  use Ehos.DataCase, async: false

  import ExUnit.CaptureIO
  import ExUnit.CaptureLog
  import Ehos.AccountsFixtures
  import Ehos.SecondFactorFixtures

  alias Ehos.Accounts.SecondFactor
  alias Ehos.Accounts.SecondFactor.Vault
  alias Ehos.Release

  @moduletag evidence: "D-257"

  test "says that the key is right when it reads the phone added last" do
    phone()

    assert capture_io(&Release.check_second_factor_key/0) == "second_factor_key: right\n"
  end

  test "says that the key is wrong when it does not read the phone added last" do
    under_another_key(phone())

    assert capture_io(&Release.check_second_factor_key/0) == "second_factor_key: wrong\n"
  end

  test "says that nobody has a phone, so that nothing proves the key" do
    assert capture_io(&Release.check_second_factor_key/0) == "second_factor_key: no_phone\n"
  end

  # `bin/ehos eval` starts no server, so nothing holds the key until the command starts the vault:
  # without it the query of a secret raises.
  test "tells a right key from a wrong one where no server runs, and stops what it started" do
    factor = phone()
    stop_vault()

    assert capture_io(&Release.check_second_factor_key/0) == "second_factor_key: right\n"
    assert Process.whereis(Vault) == nil

    under_another_key(factor)

    assert capture_io(&Release.check_second_factor_key/0) == "second_factor_key: wrong\n"
  end

  test "raises and prints no answer when the database does not answer" do
    unreachable_database()

    {output, _log} =
      with_log(fn ->
        capture_io(fn ->
          assert_raise DBConnection.ConnectionError, &Release.check_second_factor_key/0
        end)
      end)

    assert output == ""
  end

  defp phone do
    secret = SecondFactor.new_app_secret()

    {:ok, %{factor: factor}} =
      SecondFactor.add_app(person_fixture(), "Phone", secret, app_code(secret))

    factor
  end

  defp stop_vault do
    :ok = Supervisor.terminate_child(Ehos.Supervisor, Vault)
    on_exit(fn -> {:ok, _vault} = Supervisor.restart_child(Ehos.Supervisor, Vault) end)
  end

  # A pool of its own, to a port nothing listens on, in place of the sandbox for this process.
  defp unreachable_database do
    pool =
      start_supervised!(
        {Repo,
         name: nil,
         pool: DBConnection.ConnectionPool,
         pool_size: 1,
         hostname: "localhost",
         port: 1,
         queue_target: 50,
         queue_interval: 100,
         log: false}
      )

    Repo.put_dynamic_repo(pool)
  end
end
