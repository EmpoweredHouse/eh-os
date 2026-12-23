defmodule Ehos.Accounts.SecondFactorKeyTest do
  # D-257, #2831: a phone is added only under the key of second factors that wrote the secrets
  # already in the database, and a server under another key says so as it starts.
  use Ehos.DataCase, async: true

  import ExUnit.CaptureLog
  import Ehos.AccountsFixtures
  import Ehos.SecondFactorFixtures

  alias Ehos.Accounts
  alias Ehos.Accounts.SecondFactor
  alias Ehos.Accounts.SecondFactor.{Factor, KeyCheck}

  @moduletag evidence: "D-257"

  setup do
    %{person: person_fixture()}
  end

  test "the first phone writes the check, and later phones under the same key are added", c do
    assert SecondFactor.key_check() == :none

    assert {:ok, _first} = add(c.person, "First")
    assert SecondFactor.key_check() == :ok
    assert {:ok, %{recovery_codes: nil}} = add(c.person, "Second")
    assert {:ok, _other} = add(person_fixture(), "Phone")
  end

  test "under another key than the check's, adds no phone, and the server says so", c do
    Repo.insert!(%KeyCheck{id: true, check: "unused"}) |> under_another_key()

    assert add(c.person, "Phone") == {:error, :wrong_key}
    assert SecondFactor.list_factors(c.person) == []
    assert SecondFactor.key_check() == :wrong_key

    assert capture_log(fn -> assert Accounts.log_second_factor_key() == :ok end) =~
             "The key of second factors is not the one this database was made with"
  end

  test "with a phone under another key and no check yet, adds no phone and writes no check", c do
    other = person_fixture()
    {:ok, %{factor: factor}} = add(other, "Phone")
    Repo.delete_all(KeyCheck)
    under_another_key(factor)

    assert add(c.person, "Phone") == {:error, :wrong_key}
    assert SecondFactor.key_check() == :none
  end

  test "writes nothing to the log before the first phone, or under the right key", c do
    assert capture_log(fn -> Accounts.log_second_factor_key() end) == ""

    {:ok, _added} = add(c.person, "Phone")
    assert capture_log(fn -> Accounts.log_second_factor_key() end) == ""
  end

  defp add(person, name) do
    secret = SecondFactor.new_app_secret()
    SecondFactor.add_app(person, name, secret, app_code(secret))
  end

  # The row as a restore without its key leaves it: written under a key the vault does not hold.
  # The column's type would encrypt it again with the vault's key, so the bytes go in as they are.
  defp under_another_key(%KeyCheck{}),
    do:
      Repo.query!(~s(UPDATE second_factor_key_checks SET "check" = $1), [
        foreign("EHOS second factor key")
      ])

  defp under_another_key(%Factor{id: id}),
    do:
      Repo.query!("UPDATE second_factors SET totp_secret = $1 WHERE id = $2", [
        foreign(SecondFactor.new_app_secret()),
        Ecto.UUID.dump!(id)
      ])

  defp foreign(plaintext) do
    {:ok, ciphertext} =
      Cloak.Ciphers.AES.GCM.encrypt(plaintext,
        key: :crypto.strong_rand_bytes(32),
        tag: "AES.GCM.V1",
        iv_length: 12
      )

    ciphertext
  end
end
