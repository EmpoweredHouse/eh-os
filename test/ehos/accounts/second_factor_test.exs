defmodule Ehos.Accounts.SecondFactorTest do
  # D-257: the secret of a phone, kept encrypted with a key of its own; the check of its codes, with
  # the limits on wrong ones; and the recovery codes, each of which works once.
  use Ehos.DataCase, async: true

  import Ehos.AccountsFixtures

  alias Ehos.Accounts.SecondFactor
  alias Ehos.Accounts.SecondFactor.{Factor, RecoveryCode}

  @moduletag evidence: "D-257"

  # A time at the start of a 30-second step, so a test knows which step a code is of.
  @now ~U[2026-12-22 12:00:00Z]
  @window_ms 15 * 60 * 1000

  setup do
    mock_utc_now(@now)
    person = person_fixture()
    secret = SecondFactor.new_app_secret()

    {:ok, %{factor: factor, recovery_codes: recovery_codes}} =
      SecondFactor.add_app(person, "Work phone", secret, code(secret, -30))

    %{person: person, secret: secret, factor: factor, recovery_codes: recovery_codes}
  end

  describe "add_app/4" do
    test "keeps the phone with its name, and shows 10 recovery codes once, for the first factor",
         c do
      assert %Factor{kind: :totp, name: "Work phone"} = c.factor
      assert length(c.recovery_codes) == 10
      assert Enum.all?(c.recovery_codes, &(&1 =~ ~r/\A[A-Z2-9]{4}(-[A-Z2-9]{4}){3}\z/))
      assert c.recovery_codes |> Enum.uniq() |> length() == 10
      assert SecondFactor.has_second_factor?(c.person)
    end

    test "makes no new recovery codes for a second phone", c do
      secret = SecondFactor.new_app_secret()

      assert {:ok, %{factor: %Factor{name: "Spare phone"}, recovery_codes: nil}} =
               SecondFactor.add_app(c.person, "Spare phone", secret, code(secret, 0))

      assert c.person |> SecondFactor.list_factors() |> Enum.map(& &1.name) ==
               ["Work phone", "Spare phone"]

      assert {:ok, %{left: 9}} =
               SecondFactor.check_recovery_code(c.person, :password, hd(c.recovery_codes))
    end

    test "is refused with a code the phone did not make, and keeps nothing" do
      person = person_fixture()
      secret = SecondFactor.new_app_secret()

      assert SecondFactor.add_app(person, "Phone", secret, wrong_code(secret)) ==
               {:error, :invalid_code}

      assert SecondFactor.list_factors(person) == []
      refute SecondFactor.has_second_factor?(person)
    end

    test "is refused without a name, and keeps nothing" do
      person = person_fixture()
      secret = SecondFactor.new_app_secret()

      assert {:error, %Ecto.Changeset{errors: [name: {"can't be blank", _validation}]}} =
               SecondFactor.add_app(person, "", secret, code(secret, 0))

      assert SecondFactor.list_factors(person) == []
    end

    test "raises for a secret of another size, with an error that does not hold it", c do
      secret = :crypto.strong_rand_bytes(16)

      error =
        assert_raise ArgumentError, fn ->
          SecondFactor.add_app(c.person, "Phone", secret, "123456")
        end

      refute inspect(error, limit: :infinity) =~ inspect(secret, limit: :infinity)
    end

    test "is refused past 10 phones, and keeps nothing", c do
      for n <- 2..10 do
        secret = SecondFactor.new_app_secret()
        {:ok, _added} = SecondFactor.add_app(c.person, "Phone #{n}", secret, code(secret, 0))
      end

      secret = SecondFactor.new_app_secret()

      assert SecondFactor.add_app(c.person, "Phone 11", secret, code(secret, 0)) ==
               {:error, :too_many_factors}

      assert length(SecondFactor.list_factors(c.person)) == 10
    end

    test "accepts the code it was added with no second time", c do
      assert SecondFactor.check_app_code(c.person, :password, code(c.secret, -30)) ==
               {:error, :invalid_code}
    end
  end

  describe "list_factors/1" do
    test "gives each phone's kind and name, never its secret", c do
      assert [%Factor{kind: :totp, name: "Work phone", totp_secret: nil, totp_last_step: nil}] =
               SecondFactor.list_factors(c.person)
    end
  end

  describe "the secret of a phone" do
    test "is kept encrypted, so a copy of the database alone gives no codes", c do
      %{rows: [[stored]]} =
        Repo.query!("SELECT totp_secret FROM second_factors WHERE id = $1", [
          Ecto.UUID.dump!(c.factor.id)
        ])

      refute stored =~ c.secret
      assert Repo.get!(Factor, c.factor.id).totp_secret == c.secret
    end

    test "that another key encrypted, as in a database restored without its key, accepts no code",
         c do
      other_key = [
        ciphers: [
          default:
            {Cloak.Ciphers.AES.GCM,
             tag: "AES.GCM.V1", key: :crypto.strong_rand_bytes(32), iv_length: 12}
        ]
      ]

      {:ok, encrypted} = Cloak.Vault.encrypt(other_key, c.secret)

      Repo.query!("UPDATE second_factors SET totp_secret = $1 WHERE id = $2", [
        encrypted,
        Ecto.UUID.dump!(c.factor.id)
      ])

      assert SecondFactor.check_app_code(c.person, :password, code(c.secret, 0)) ==
               {:error, :invalid_code}
    end
  end

  describe "check_app_code/3" do
    test "accepts the code of the current 30 seconds", c do
      assert SecondFactor.check_app_code(c.person, :password, code(c.secret, 0)) ==
               {:ok, %{wrong_codes: 0, answered: c.factor.id}}
    end

    test "accepts the code of the 30 seconds before, and none older", c do
      mock_utc_now(DateTime.add(@now, 60))

      # Two steps back, and after the step of the last code accepted: refused for its age alone.
      assert SecondFactor.check_app_code(c.person, :password, code(c.secret, 0)) ==
               {:error, :invalid_code}

      assert SecondFactor.check_app_code(c.person, :password, code(c.secret, 30)) ==
               {:ok, %{wrong_codes: 1, answered: c.factor.id}}
    end

    test "accepts a code from any of the person's phones", c do
      secret = SecondFactor.new_app_secret()

      {:ok, %{factor: spare}} =
        SecondFactor.add_app(c.person, "Spare phone", secret, code(secret, -30))

      assert SecondFactor.check_app_code(c.person, :password, code(secret, 0)) ==
               {:ok, %{wrong_codes: 0, answered: spare.id}}
    end

    test "refuses a code it accepted once, and an earlier one still within the 30 seconds before",
         c do
      mock_utc_now(DateTime.add(@now, 60))

      assert {:ok, _accepted} =
               SecondFactor.check_app_code(c.person, :password, code(c.secret, 60))

      assert SecondFactor.check_app_code(c.person, :mailbox, code(c.secret, 60)) ==
               {:error, :invalid_code}

      assert SecondFactor.check_app_code(c.person, :password, code(c.secret, 30)) ==
               {:error, :invalid_code}
    end

    test "accepts a code typed with spaces or a dash between its groups", c do
      {head, tail} = c.secret |> code(0) |> String.split_at(3)

      assert SecondFactor.check_app_code(c.person, :password, " #{head} -#{tail}\n") ==
               {:ok, %{wrong_codes: 0, answered: c.factor.id}}
    end

    test "refuses on a second node a code that the first accepted", c do
      assert {:ok, _accepted} =
               SecondFactor.check_app_code(c.person, :password, code(c.secret, 0))

      # The second node's counts are its own, in its memory, and have counted nothing yet.
      Ehos.RateLimits.stub_hits(%{app_code_key(c.person, :password) => {:allow, 1}})

      assert SecondFactor.check_app_code(c.person, :password, code(c.secret, 0)) ==
               {:error, :invalid_code}
    end

    test "refuses text that is not a code of six digits", c do
      for typed <- ["", "12345", "1234567", "abcdef", "12 34 56 7", nil, 123_456] do
        assert SecondFactor.check_app_code(c.person, :password, typed) == {:error, :invalid_code}
      end
    end

    test "refuses every code of a person who has no phone" do
      person = person_fixture()

      assert SecondFactor.check_app_code(person, :password, "123456") == {:error, :invalid_code}
    end

    test "counts each code on this node, 10 in 15 minutes for each kind of first factor", c do
      Ehos.RateLimits.stub_hits()

      assert {:ok, _accepted} = SecondFactor.check_app_code(c.person, :mailbox, code(c.secret, 0))

      key = app_code_key(c.person, :mailbox)
      assert_received {:hit, ^key, @window_ms, 10, 1}
    end

    test "refuses past the limit on this node, before it checks the code", c do
      key = app_code_key(c.person, :password)
      Ehos.RateLimits.stub_hits(%{key => {:deny, 5000}})

      assert SecondFactor.check_app_code(c.person, :password, code(c.secret, 0)) ==
               {:error, {:too_many_attempts, 5000, :first}}

      # The code was not used: the next node, or this one later, still accepts it.
      Ehos.RateLimits.stub_hits(%{key => {:allow, 1}})

      assert SecondFactor.check_app_code(c.person, :password, code(c.secret, 0)) ==
               {:ok, %{wrong_codes: 0, answered: c.factor.id}}
    end

    test "says only of the first refusal of a window that it is the first", c do
      key = app_code_key(c.person, :password)
      Ehos.RateLimits.stub_hits(%{key => {:deny, 5000}})

      assert SecondFactor.check_app_code(c.person, :password, "123456") ==
               {:error, {:too_many_attempts, 5000, :first}}

      assert SecondFactor.check_app_code(c.person, :password, "123456") ==
               {:error, {:too_many_attempts, 5000, :again}}

      # The mark ends when the limit's window does, not 15 minutes after the first refusal.
      mark = key <> ":refused"
      assert_received {:hit, ^mark, 5000, 1, 1}
    end

    test "gives back the attempt of a correct code, so it does not count against the limit", c do
      key = app_code_key(c.person, :password)
      :ok = Ehos.RateLimitImpl.give_back(key)
      before = Ehos.RateLimitImpl.get(key, @window_ms)

      assert {:ok, _accepted} =
               SecondFactor.check_app_code(c.person, :password, code(c.secret, 0))

      assert Ehos.RateLimitImpl.get(key, @window_ms) == before
    end

    test "says how many wrong codes in a row came before a correct one", c do
      wrong_codes(c.person, :password, 11, c.secret)

      assert SecondFactor.check_app_code(c.person, :password, code(c.secret, 0)) ==
               {:ok, %{wrong_codes: 11, answered: c.factor.id}}

      mock_utc_now(DateTime.add(@now, 30))

      assert SecondFactor.check_app_code(c.person, :password, code(c.secret, 30)) ==
               {:ok, %{wrong_codes: 0, answered: c.factor.id}}
    end
  end

  describe "99 wrong codes in a row" do
    test "leave a correct code accepted", c do
      wrong_codes(c.person, :password, 99, c.secret)

      assert SecondFactor.check_app_code(c.person, :password, code(c.secret, 0)) ==
               {:ok, %{wrong_codes: 99, answered: c.factor.id}}
    end
  end

  describe "100 wrong codes in a row" do
    setup c do
      wrong_codes(c.person, :password, 100, c.secret)
      :ok
    end

    test "refuse a correct code after the same kind of first factor", c do
      assert SecondFactor.check_app_code(c.person, :password, code(c.secret, 0)) ==
               {:error, :stopped}

      # Refused, the code was not used: once the count starts again, it is accepted.
      :ok = SecondFactor.start_count_again(c.person)

      assert SecondFactor.check_app_code(c.person, :password, code(c.secret, 0)) ==
               {:ok, %{wrong_codes: 0, answered: c.factor.id}}
    end

    test "leave a correct code after another kind of first factor accepted", c do
      assert SecondFactor.check_app_code(c.person, :mailbox, code(c.secret, 0)) ==
               {:ok, %{wrong_codes: 0, answered: c.factor.id}}

      # A correct code after a mailed link does not start the password's count again.
      mock_utc_now(DateTime.add(@now, 30))

      assert SecondFactor.check_app_code(c.person, :password, code(c.secret, 30)) ==
               {:error, :stopped}
    end

    test "start again after a recovery code given after the same kind of first factor", c do
      assert {:ok, _left} =
               SecondFactor.check_recovery_code(c.person, :password, hd(c.recovery_codes))

      assert SecondFactor.check_app_code(c.person, :password, code(c.secret, 0)) ==
               {:ok, %{wrong_codes: 0, answered: c.factor.id}}
    end
  end

  describe "check_recovery_code/3" do
    test "accepts a recovery code once", c do
      [code | _rest] = c.recovery_codes

      {:ok, hash} = RecoveryCode.typed_hash(code)
      used = Repo.get_by!(RecoveryCode, code_hash: hash)

      assert SecondFactor.check_recovery_code(c.person, :password, code) ==
               {:ok, %{left: 9, answered: used.id}}

      assert SecondFactor.check_recovery_code(c.person, :password, code) ==
               {:error, :invalid_code}

      assert SecondFactor.check_recovery_code(c.person, :mailbox, code) ==
               {:error, :invalid_code}
    end

    test "accepts a code as a person may type it: in small letters, with spaces, without dashes",
         c do
      typed = c.recovery_codes |> hd() |> String.downcase() |> String.replace("-", " ")

      assert {:ok, %{left: 9, answered: _used}} =
               SecondFactor.check_recovery_code(c.person, :password, typed)
    end

    test "refuses on a second node a code that the first accepted", c do
      [code | _rest] = c.recovery_codes
      assert {:ok, _left} = SecondFactor.check_recovery_code(c.person, :password, code)

      Ehos.RateLimits.stub_hits(%{recovery_code_key(c.person, :password) => {:allow, 1}})

      assert SecondFactor.check_recovery_code(c.person, :password, code) ==
               {:error, :invalid_code}
    end

    test "refuses the code of another person", c do
      other = person_fixture()
      secret = SecondFactor.new_app_secret()
      {:ok, _added} = SecondFactor.add_app(other, "Phone", secret, code(secret, 0))

      assert SecondFactor.check_recovery_code(other, :password, hd(c.recovery_codes)) ==
               {:error, :invalid_code}
    end

    test "refuses text that cannot be a code", c do
      for typed <- ["", "ABCD-EFGH", String.duplicate("A", 100), nil, <<255, 254>>] do
        assert SecondFactor.check_recovery_code(c.person, :password, typed) ==
                 {:error, :invalid_code}
      end
    end

    test "counts on this node in a count of its own, 10 in 15 minutes for each kind of first factor",
         c do
      key = recovery_code_key(c.person, :mailbox)
      Ehos.RateLimits.stub_hits(%{key => {:deny, 7000}})

      assert SecondFactor.check_recovery_code(c.person, :mailbox, hd(c.recovery_codes)) ==
               {:error, {:too_many_attempts, 7000, :first}}

      assert_received {:hit, ^key, @window_ms, 10, 1}

      assert {:ok, %{left: 9, answered: _used}} =
               SecondFactor.check_recovery_code(c.person, :password, hd(c.recovery_codes))
    end
  end

  describe "new_recovery_codes/1" do
    test "makes 10 new codes and ends the old ones", c do
      assert {:ok, codes} = SecondFactor.new_recovery_codes(c.person)
      assert length(codes) == 10
      assert MapSet.disjoint?(MapSet.new(codes), MapSet.new(c.recovery_codes))

      assert SecondFactor.check_recovery_code(c.person, :password, hd(c.recovery_codes)) ==
               {:error, :invalid_code}

      assert {:ok, %{left: 9, answered: _used}} =
               SecondFactor.check_recovery_code(c.person, :password, hd(codes))
    end

    test "keeps only the hashes of the codes", c do
      hashes = Repo.all(from r in RecoveryCode, select: r.code_hash)

      for code <- c.recovery_codes, hash <- hashes do
        refute hash =~ code
        refute hash =~ String.replace(code, "-", "")
      end
    end
  end

  # Wrong codes after `first`, each one counted by the database; the node's count is not reached.
  defp wrong_codes(person, first, count, secret) do
    Ehos.RateLimits.stub_hits(%{app_code_key(person, first) => {:allow, 1}})

    for _attempt <- 1..count,
        do:
          {:error, :invalid_code} = SecondFactor.check_app_code(person, first, wrong_code(secret))

    Ehos.RateLimits.stub_hits()
  end

  # The code `secret` makes `offset` seconds from now.
  defp code(secret, offset),
    do: NimbleTOTP.verification_code(secret, time: DateTime.add(@now, offset))

  # A code of six digits that `secret` makes for none of the steps around now.
  defp wrong_code(secret) do
    made = for offset <- -90..90//30, do: code(secret, offset)

    Stream.repeatedly(fn -> 6 |> :crypto.strong_rand_bytes() |> digits() end)
    |> Enum.find(&(&1 not in made))
  end

  defp digits(bytes), do: for(<<byte <- bytes>>, into: "", do: Integer.to_string(rem(byte, 10)))

  defp app_code_key(person, first), do: "accounts:second_factor:totp:#{person.id}:#{first}"

  defp recovery_code_key(person, first),
    do: "accounts:second_factor:recovery_code:#{person.id}:#{first}"

  defp mock_utc_now(now), do: Hammox.stub(Ehos.ClockMock, :utc_now, fn -> now end)
end
