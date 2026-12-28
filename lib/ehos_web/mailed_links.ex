defmodule EhosWeb.MailedLinks do
  @moduledoc """
  Finds what a link that EHOS mailed is for, by its token: an invitation, a new password or a
  sign-in (D-163). `EhosWeb.MailedLinkController` draws its page, and `EhosWeb.PasskeyController`
  asks for the passkey of its person.
  """

  alias Ehos.Accounts
  alias Ehos.Accounts.Person

  @typedoc "A link's kind and its person; for an invitation, the environment it was made for too."
  @type link ::
          {:invitation, Person.t(), {Ecto.UUID.t(), Ecto.UUID.t()} | nil}
          | {:reset, Person.t()}
          | {:sign_in, Person.t()}

  @doc "The link of `token`, or `nil` when it was used, expired or never made. It uses nothing."
  @spec find(String.t()) :: link() | nil
  def find(token), do: invitation(token) || reset(token) || sign_in(token)

  defp invitation(token) do
    case Accounts.get_invitation(token) do
      {person, target} -> {:invitation, person, target}
      nil -> nil
    end
  end

  defp reset(token) do
    case Accounts.get_password_reset(token) do
      %Person{} = person -> {:reset, person}
      nil -> nil
    end
  end

  defp sign_in(token) do
    case Accounts.get_person_by_magic_link_token(token) do
      %Person{} = person -> {:sign_in, person}
      nil -> nil
    end
  end
end
