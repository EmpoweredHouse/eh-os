defmodule Ehos.AccountsFixtures do
  @moduledoc """
  This module defines test helpers for creating
  entities via the `Ehos.Accounts` context.
  """

  import Ecto.Query

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope

  def unique_person_email, do: "person#{System.unique_integer()}@example.com"
  def valid_person_password, do: "hello world!"

  def valid_person_attributes(attrs \\ %{}) do
    Enum.into(attrs, %{
      email: unique_person_email()
    })
  end

  def unconfirmed_person_fixture(attrs \\ %{}) do
    {:ok, person} =
      attrs
      |> valid_person_attributes()
      |> Accounts.register_person()

    person
  end

  def person_fixture(attrs \\ %{}) do
    person = unconfirmed_person_fixture(attrs)

    {token, _hashed} = generate_person_magic_link_token(person)

    {:ok, {person, _expired_tokens}} =
      Accounts.login_person_by_magic_link(token)

    person
  end

  @doc """
  A credential for EHOS's API for `person`, let in as an invitation lets them in (D-131): they hold
  `ehos.member`, without which EHOS's API is not theirs.
  """
  def ehos_credential(person) do
    _ = Ehos.Authority.bind_member(person)
    Ehos.Credentials.issue(Scope.for_person(person), :ehos)
  end

  def person_scope_fixture do
    person = person_fixture()
    person_scope_fixture(person)
  end

  def person_scope_fixture(person) do
    Scope.for_person(person)
  end

  def set_password(person) do
    {:ok, {person, _expired_tokens}} =
      Accounts.update_person_password(Scope.for_person(person), %{
        password: valid_person_password(),
        # Asked for only of a person who has a password: this fixture's own.
        current_password: valid_person_password()
      })

    # The notice of the new password is the fixture's own, not what the test looks for.
    receive do
      {:email, %Swoosh.Email{subject: "A new password" <> _}} -> :ok
    after
      0 -> :ok
    end

    person
  end

  # A link that changes the person's address to `email`, as the settings page mails it, made
  # without mailing or recording anything.
  def override_token_authenticated_at(token, authenticated_at) when is_binary(token) do
    Ehos.Repo.update_all(
      from(t in Accounts.PersonToken,
        where: t.token == ^token
      ),
      set: [authenticated_at: authenticated_at]
    )
  end

  @doc """
  The token of a new session for `person`, signed in just now with the first factor `first`, as
  they are now. It records no sign-in, which `Ehos.Accounts.generate_person_session_token/3`
  does, so a test reads only the rows of what it does.
  """
  def person_session_token(person, first \\ :password) do
    current = Accounts.get_person!(person.id)

    {token, row} =
      Accounts.PersonToken.build_session_token(Accounts.authenticated(current, first))

    Ehos.Repo.insert!(row)
    token
  end

  def generate_person_magic_link_token(person) do
    {encoded_token, person_token} = Accounts.PersonToken.build_email_token(person, "login")
    Ehos.Repo.insert!(person_token)
    {encoded_token, person_token.token}
  end

  @doc """
  A sign-in of `person` from the terminal (D-89), as the token endpoint starts one: its refresh
  token, issued now for a sign-in at EHOS `:ago` seconds back, living `:ttl` seconds.
  """
  def terminal_sign_in_fixture(person, opts \\ []) do
    {:ok, issued} =
      Attesto.RefreshToken.issue(
        Ehos.SignIn.RefreshStore,
        %{
          subject: person.id,
          client_id: Keyword.get(opts, :client_id, "ehosctl"),
          scope: ["openid"],
          auth_time: System.os_time(:second) - Keyword.get(opts, :ago, 0),
          claims: terminal_claims(Keyword.get(opts, :factors))
        },
        ttl: Keyword.get(opts, :ttl, 3 * 86_400)
      )

    issued
  end

  # D-257: a terminal's sign-in from before EHOS recorded factors names none, and counts as one.
  defp terminal_claims(nil), do: %{"granted" => [], "sid" => nil}

  defp terminal_claims(%Accounts.Factors{} = factors),
    do: %{"granted" => [], "sid" => nil, "factors" => Accounts.Factors.to_claims(factors)}

  @doc """
  A sign-in of `person` from an AI assistant (D-214) to `environment`, as the token endpoint keeps
  it: `mcp-inspector` unless `:client_id` names another, under `:scopes`, made `:ago` seconds ago.
  """
  def assistant_sign_in_fixture(person, environment, opts \\ []) do
    {:ok, issued} =
      Attesto.RefreshToken.issue(
        Ehos.SignIn.RefreshStore,
        %{
          subject: person.id,
          client_id: Keyword.get(opts, :client_id, "mcp-inspector"),
          scope: Keyword.get(opts, :scopes, ["ehos.mcp.read"]),
          auth_time: System.os_time(:second) - Keyword.get(opts, :ago, 0),
          claims: %{
            "granted" => [Ehos.Credentials.assistant_address(environment)],
            "sid" => nil,
            "environment" => environment.id
          }
        },
        ttl: Keyword.get(opts, :ttl, 86_400)
      )

    issued
  end

  def offset_person_token(token, amount_to_add, unit) do
    dt = DateTime.add(DateTime.utc_now(:second), amount_to_add, unit)

    Ehos.Repo.update_all(
      from(ut in Accounts.PersonToken, where: ut.token == ^token),
      set: [inserted_at: dt, authenticated_at: dt]
    )
  end
end
