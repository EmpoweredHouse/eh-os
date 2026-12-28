defmodule Ehos.SecondFactorFixtures do
  @moduledoc """
  A person's second factor in a test (D-257), added as `Ehos.Accounts.SecondFactor` adds one:
  nothing outside `Ehos.Accounts` may call it, so this module stands outside its boundary.
  """
  use Boundary, top_level?: true, check: [out: false]

  alias Cloak.Ciphers.AES.GCM
  alias Ehos.Accounts
  alias Ehos.Accounts.{Authentication, Factors, PersonToken, SecondFactor}

  @doc """
  A phone added as `person`'s second factor (D-257), with its secret and the recovery codes shown
  for it. It is added with the code of the 30 seconds before now, so a code of now is still
  accepted once.
  """
  def second_factor_fixture(person) do
    secret = SecondFactor.new_app_secret()

    {:ok, %{recovery_codes: recovery_codes}} =
      SecondFactor.add_app(person, "Phone", secret, app_code(secret, -30))

    %{secret: secret, recovery_codes: recovery_codes}
  end

  @doc """
  Writes the secret of `factor` as a restore without its key leaves it: encrypted under a key the
  vault does not hold (#2831). The column's type would encrypt it again with the vault's key, so
  the bytes go in as they are.
  """
  def under_another_key(factor) do
    {:ok, ciphertext} =
      GCM.encrypt(SecondFactor.new_app_secret(),
        key: :crypto.strong_rand_bytes(32),
        tag: "AES.GCM.V1",
        iv_length: 12
      )

    %{num_rows: 1} =
      Ehos.Repo.query!("UPDATE second_factors SET totp_secret = $1 WHERE id = $2", [
        ciphertext,
        Ecto.UUID.dump!(factor.id)
      ])

    :ok
  end

  @doc """
  A passkey added as `person`'s second factor (D-257), made by `authenticator` at the console as
  `EhosWeb.Passkeys.relying_party/0` names it. It answers the authenticator, which uses the
  passkey with `passkey_answer/3`.
  """
  def passkey_fixture(person, authenticator \\ Ehos.SoftAuthenticator.new(), name \\ "Laptop") do
    rp = EhosWeb.Passkeys.relying_party()
    {challenge, options} = SecondFactor.passkey_registration(person, rp)

    {authenticator, registration} =
      Ehos.SoftAuthenticator.register(authenticator, options, rp.origin)

    {:ok, _added} = SecondFactor.add_passkey(person, name, challenge, registration)
    authenticator
  end

  @doc """
  What the browser posts when `authenticator` answers a new challenge that a page gave for
  `purpose`: by default, the question for a second factor of `person`, or the log-in page for
  `nil`. The answer carries the signed challenge, as the hook posts it.
  """
  def passkey_answer(authenticator, person, purpose \\ nil) do
    purpose = purpose || if(person, do: :second_factor, else: :sign_in)
    rp = EhosWeb.Passkeys.relying_party()
    %{options: options, token: token} = EhosWeb.Passkeys.options(person, purpose)
    {_authenticator, answer} = Ehos.SoftAuthenticator.assert(authenticator, options, rp.origin)
    Map.put(answer, "token", token)
  end

  @doc "The code that the phone with `secret` shows `offset` seconds from now."
  def app_code(secret, offset \\ 0) do
    NimbleTOTP.verification_code(secret,
      time: DateTime.add(Ehos.Clock.current().utc_now(), offset)
    )
  end

  @doc "A code of six digits that the phone with `secret` makes for none of the steps around now."
  def wrong_app_code(secret) do
    made = for offset <- -90..90//30, do: app_code(secret, offset)

    Stream.repeatedly(fn -> :rand.uniform(1_000_000) - 1 end)
    |> Stream.map(&(&1 |> Integer.to_string() |> String.pad_leading(6, "0")))
    |> Enum.find(&(&1 not in made))
  end

  @doc """
  A session token of `person` signed in with `factors`, with its sign-in `sign_in_sid`, as a
  sign-in through the question for a second factor leaves one: `first` and, unless `second` is
  `nil`, the second factor given.
  """
  @spec session_token_with(
          Ehos.Accounts.Person.t(),
          {Factors.first(), Factors.second() | nil},
          String.t() | nil
        ) :: binary()
  def session_token_with(person, {first, second}, sign_in_sid \\ nil) do
    now = DateTime.truncate(Ehos.Clock.current().utc_now(), :second)
    factors = %Factors{first: first, second: second, second_at: if(second, do: now)}

    authentication = %Authentication{
      person: Accounts.get_person!(person.id),
      factors: factors,
      at: now
    }

    {token, row} = PersonToken.build_session_token(authentication, sign_in_sid)
    Ehos.Repo.insert!(row)
    token
  end

  @doc """
  The token of a link that shows the mailbox of `person` before their first second factor, as
  `Ehos.Accounts.request_second_factor_link/3` mails one, asked for in the session `keep` (D-257).
  """
  @spec second_factor_link(Ehos.Accounts.Person.t(), binary()) :: String.t()
  def second_factor_link(person, keep) do
    sign_in_sid = Accounts.session_sign_in_sid(keep)
    {token, row} = PersonToken.build_second_factor_token(person, sign_in_sid)
    Ehos.Repo.insert!(row)
    token
  end
end
