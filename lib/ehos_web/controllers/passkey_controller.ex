defmodule EhosWeb.PasskeyController do
  @moduledoc """
  Gives the browser the options of a passkey on the pages before a sign-in (D-257), which open no
  live connection (D-261). EHOS keeps nothing until a passkey answers.
  """
  use EhosWeb, :controller

  alias EhosWeb.{MailedLinks, Passkeys, SecondFactorController}

  @doc """
  `POST /people/passkey-options`: a new challenge. With `"for" => "sign_in"`, for any passkey, which
  signs in alone. With `"for" => "second_factor"`, for the passkeys of the person of the link that
  `"token"` names, or, without a token, of the person whose password this browser gave. 404, and
  nothing in it, when there is no such person.
  """
  @spec options(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def options(conn, %{"for" => "sign_in"}), do: json(conn, Passkeys.options(nil, :sign_in))

  def options(conn, %{"for" => "second_factor"} = params) do
    case person(conn, params) do
      nil -> none(conn)
      person -> json(conn, Passkeys.options(person, :second_factor))
    end
  end

  def options(conn, _params), do: none(conn)

  defp person(_conn, %{"token" => token}) when is_binary(token) and token != "" do
    case MailedLinks.find(token) do
      {:invitation, person, _target} -> person
      {_kind, person} -> person
      nil -> nil
    end
  end

  defp person(conn, _params) do
    case SecondFactorController.question(conn) do
      {:ok, %{person: person}} -> person
      {:error, :expired} -> nil
    end
  end

  defp none(conn), do: conn |> put_status(:not_found) |> json(%{})
end
