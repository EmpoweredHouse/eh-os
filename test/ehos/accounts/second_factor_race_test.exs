defmodule Ehos.Accounts.SecondFactorRaceTest do
  # D-257: what two connections do at the same moment, as two nodes would. Their transactions have
  # to see each other: see Ehos.Unboxed.
  use Ehos.DataCase, async: false

  import Ehos.Unboxed, only: [await_waiting_on_lock: 3, commit: 1, hold: 1, remove_people: 1]

  alias Ehos.Accounts
  alias Ehos.Accounts.SecondFactor
  alias Ehos.Accounts.SecondFactor.{Factor, RecoveryCode, WrongCodes}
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

  test "two first phones added at once make the recovery codes once" do
    second_secret = SecondFactor.new_app_secret()

    person =
      Unboxed.run(fn ->
        {:ok, person} =
          Accounts.register_person(%{email: "second-factor-#{System.unique_integer()}@x.com"})

        person
      end)

    on_exit(fn -> remove_people([person.id]) end)
    first_secret = SecondFactor.new_app_secret()

    holder =
      hold(fn ->
        {:ok, %{recovery_codes: [_ | _]}} =
          SecondFactor.add_app(person, "Work phone", first_secret, code(first_secret, 0))
      end)

    {second, backend} =
      Unboxed.async(fn ->
        SecondFactor.add_app(person, "Spare phone", second_secret, code(second_secret, 0))
      end)

    await_waiting_on_lock(second, backend, "transactionid")
    commit(holder)

    assert {:ok, %{recovery_codes: nil}} = Task.await(second)

    Unboxed.run(fn ->
      assert Repo.aggregate(from(r in RecoveryCode, where: r.person_id == ^person.id), :count) ==
               10
    end)
  end

  # Without a transaction around the check, as at a sign-in, a wrong code can be counted between
  # the count of a correct one and its end.
  test "a wrong code counted while a correct one is checked stays counted", %{
    person: person,
    secret: secret
  } do
    [factor] = Unboxed.run(fn -> Repo.all(from f in Factor, where: f.person_id == ^person.id) end)

    holder =
      hold(fn -> Repo.one!(from f in Factor, where: f.id == ^factor.id, lock: "FOR UPDATE") end)

    {correct, backend} =
      Unboxed.async(fn -> SecondFactor.check_app_code(person, :password, code(secret, 0)) end)

    await_waiting_on_lock(correct, backend, "transactionid")

    assert Unboxed.run(fn ->
             SecondFactor.check_app_code(person, :password, wrong_code(secret))
           end) == {:error, :invalid_code}

    commit(holder)

    assert Task.await(correct) == {:ok, %{wrong_codes: 0, answered: factor.id}}

    assert Unboxed.run(fn ->
             Repo.all(from w in WrongCodes, where: w.person_id == ^person.id, select: w.count)
           end) ==
             [1]
  end

  # #2905: the removal of a factor holds the person's lock, as the change that ends the person's
  # other sessions does. A session's start waits on that lock, then finds the phone that answered
  # gone, and starts nothing.
  test "a session waits on the removal of the phone that answered, and does not start", %{
    person: person,
    secret: secret
  } do
    proof =
      Unboxed.run(fn ->
        mark = Accounts.second_factor_mark(person)
        {:ok, {proof, []}} = Accounts.sign_in_with_second_factor(mark, code(secret, 0), nil)
        proof
      end)

    [phone] = Unboxed.run(fn -> Repo.all(from f in Factor, where: f.person_id == ^person.id) end)
    holder = hold(fn -> {:ok, %{last: true}} = SecondFactor.remove_factor(person, phone.id) end)

    {start, backend} =
      Unboxed.async(fn -> Accounts.generate_person_session_token(proof, nil, "password") end)

    await_waiting_on_lock(start, backend, "transactionid")
    commit(holder)

    assert Task.await(start) == {:error, :changed}
  end

  defp code(secret, offset),
    do: NimbleTOTP.verification_code(secret, time: DateTime.add(@now, offset))

  defp wrong_code(secret) do
    made = for offset <- -90..90//30, do: code(secret, offset)
    Enum.find(Stream.map(0..999_999, &String.pad_leading("#{&1}", 6, "0")), &(&1 not in made))
  end
end
