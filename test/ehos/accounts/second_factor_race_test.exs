defmodule Ehos.Accounts.SecondFactorRaceTest do
  # D-257: what two connections do at the same moment, as two nodes would. Their transactions have
  # to see each other: see Ehos.Unboxed.
  use Ehos.DataCase, async: false

  import Ehos.Unboxed, only: [await_waiting_on_lock: 3, commit: 1, hold: 1, remove_people: 1]

  alias Ehos.Accounts
  alias Ehos.Accounts.SecondFactor
  alias Ehos.Accounts.SecondFactor.{RecoveryCode, WrongCodes}
  alias Ehos.Unboxed

  @moduletag evidence: "D-257"

  @now ~U[2026-12-22 12:00:00Z]

  setup do
    Hammox.stub(Ehos.ClockMock, :utc_now, fn -> @now end)
    secret = SecondFactor.new_app_secret()

    person =
      Unboxed.run(fn ->
        {:ok, person} =
          Accounts.register_person(%{email: "second-factor-#{System.unique_integer()}@x.com"})

        {:ok, _added} = SecondFactor.add_app(person, "Work phone", secret, code(secret, -30))
        person
      end)

    on_exit(fn -> remove_people([person.id]) end)

    %{person: person, secret: secret}
  end

  # The second waits on the count of wrong codes the first holds, then finds the step taken.
  test "a code accepted on one node is refused on another that checks it at the same moment", %{
    person: person,
    secret: secret
  } do
    holder =
      hold(fn ->
        {:ok, %{wrong_codes: 0}} = SecondFactor.check_app_code(person, :password, code(secret, 0))
      end)

    {second, backend} =
      Unboxed.async(fn -> SecondFactor.check_app_code(person, :password, code(secret, 0)) end)

    await_waiting_on_lock(second, backend, "transactionid")
    commit(holder)

    assert Task.await(second) == {:error, :invalid_code}
  end

  test "a correct code given while the hundredth wrong one is being counted is stopped", %{
    person: person,
    secret: secret
  } do
    Unboxed.run(fn ->
      Repo.insert_all(WrongCodes, [
        %{person_id: person.id, first_factor: :password, count: 99, updated_at: @now}
      ])
    end)

    holder =
      hold(fn ->
        {:error, :invalid_code} =
          SecondFactor.check_app_code(person, :password, wrong_code(secret))
      end)

    {second, backend} =
      Unboxed.async(fn -> SecondFactor.check_app_code(person, :password, code(secret, 0)) end)

    await_waiting_on_lock(second, backend, "transactionid")
    commit(holder)

    assert Task.await(second) == {:error, :stopped}
  end

  test "two replacements of the recovery codes at once leave 10 codes that work", %{
    person: person
  } do
    holder = hold(fn -> {:ok, _codes} = SecondFactor.new_recovery_codes(person) end)
    {second, backend} = Unboxed.async(fn -> SecondFactor.new_recovery_codes(person) end)

    await_waiting_on_lock(second, backend, "transactionid")
    commit(holder)
    assert {:ok, codes} = Task.await(second)

    Unboxed.run(fn ->
      assert Repo.aggregate(from(r in RecoveryCode, where: r.person_id == ^person.id), :count) ==
               10

      for code <- codes,
          do: assert({:ok, _left} = SecondFactor.check_recovery_code(person, :password, code))
    end)
  end

  defp code(secret, offset),
    do: NimbleTOTP.verification_code(secret, time: DateTime.add(@now, offset))

  defp wrong_code(secret) do
    made = for offset <- -90..90//30, do: code(secret, offset)
    Enum.find(Stream.map(0..999_999, &String.pad_leading("#{&1}", 6, "0")), &(&1 not in made))
  end
end
