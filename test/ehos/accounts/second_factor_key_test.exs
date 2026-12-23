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
    assert capture_log(fn -> Accounts.log_second_factor_key() end) == ""

    assert {:ok, _first} = add(c.person, "First")
    assert {:ok, %{recovery_codes: nil}} = add(c.person, "Second")
    assert {:ok, _other} = add(person_fixture(), "Phone")

    assert SecondFactor.key_check() == :ok
    assert capture_log(fn -> Accounts.log_second_factor_key() end) == ""
  end

  test "adds no phone while the phone added last does not read, and says so at start", c do
    {:ok, %{factor: factor}} = add(person_fixture(), "Phone")
    under_another_key(factor)

    assert add(c.person, "Phone") == {:error, :wrong_key}
    assert SecondFactor.list_factors(c.person) == []
    assert SecondFactor.key_check() == :wrong_key

    assert capture_log(fn -> assert Accounts.log_second_factor_key() == :ok end) =~
             "The key of second factors is not the one this database was made with"
  end

  test "adds phones again once the phones under the lost key are removed", c do
    other = person_fixture()
    {:ok, %{factor: factor}} = add(other, "Phone")
    under_another_key(factor)
    assert add(c.person, "Phone") == {:error, :wrong_key}

    assert SecondFactor.remove_factor(other, factor.id) == {:ok, %{last: true}}

    assert {:ok, _added} = add(c.person, "Phone")
    assert SecondFactor.key_check() == :ok
  end

  defp add(person, name) do
    secret = SecondFactor.new_app_secret()
    SecondFactor.add_app(person, name, secret, app_code(secret))
  end

  # The secret as a restore without its key leaves it: written under a key the vault does not
  # hold. The column's type would encrypt it again with the vault's key, so the bytes go in as
  # they are.
  defp under_another_key(factor) do
    {:ok, ciphertext} =
      Cloak.Ciphers.AES.GCM.encrypt(SecondFactor.new_app_secret(),
        key: :crypto.strong_rand_bytes(32),
        tag: "AES.GCM.V1",
        iv_length: 12
      )

    Repo.query!("UPDATE second_factors SET totp_secret = $1 WHERE id = $2", [
      ciphertext,
      Ecto.UUID.dump!(factor.id)
    ])
  end
end
