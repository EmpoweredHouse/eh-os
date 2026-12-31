defmodule Ehos.Accounts.SecondFactorKeyTest do
  # D-257, #2831: a phone is added only under the key of second factors that reads the phones
  # already in the database, and a server under another key says so as it starts.
  use Ehos.DataCase, async: true

  import ExUnit.CaptureLog
  import Ehos.AccountsFixtures
  import Ehos.SecondFactorFixtures

  alias Ehos.Accounts
  alias Ehos.Accounts.SecondFactor

  @moduletag evidence: "D-257"

  setup do
    %{person: person_fixture()}
  end

  test "adds phones under the key that reads the phones there, and logs nothing", c do
    assert SecondFactor.key_check() == :none

    assert {:ok, _first} = add(c.person, "First")
    assert {:ok, %{recovery_codes: nil}} = add(c.person, "Second")
    assert {:ok, _other} = add(person_fixture(), "Phone")

    assert SecondFactor.key_check() == :ok
    refute capture_log(fn -> Accounts.log_second_factor_key() end) =~ "key of second factors"
  end

  test "adds no phone while the phone added last does not read, and says so at start", c do
    {:ok, %{factor: factor}} = add(person_fixture(), "Phone")
    under_another_key(factor)

    assert add(c.person, "Phone") == {:error, :wrong_key}
    assert SecondFactor.list_factors(c.person) == []
    assert SecondFactor.key_check() == :wrong_key

    assert capture_log(fn -> assert Accounts.log_second_factor_key() == :ok end) =~
             ~r/The 2FA key does not read 1 of the \d+ authenticator apps/
  end

  # A database that holds phones under two keys, as one restored without its key and given phones
  # under the new one: the start says how many do not read, whichever phone was added last.
  test "says at start how many phones the key does not read", c do
    {:ok, %{factor: old}} = add(person_fixture(), "Phone")
    {:ok, _new} = add(c.person, "Phone")
    under_another_key(old)

    assert SecondFactor.key_check() == :ok
    assert SecondFactor.unread_phones() |> Map.fetch!(:unread) == 1

    assert capture_log(fn -> Accounts.log_second_factor_key() end) =~
             ~r/does not read 1 of the \d+ authenticator apps/
  end

  test "adds phones again once the phones under the lost key are removed", c do
    other = person_fixture()
    {:ok, %{factor: factor}} = add(other, "Phone")
    under_another_key(factor)
    assert add(c.person, "Phone") == {:error, :wrong_key}

    assert SecondFactor.remove_factor(other, factor.id) == {:ok, %{last: true, kind: :totp}}

    assert {:ok, _added} = add(c.person, "Phone")
    assert SecondFactor.key_check() == :ok
  end

  defp add(person, name) do
    secret = SecondFactor.new_app_secret()
    SecondFactor.add_app(person, name, secret, app_code(secret))
  end
end
