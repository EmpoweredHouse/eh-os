defmodule EhosWeb.SecondFactorController do
  @moduledoc """
  Asks a person who gave a correct password for their second factor (D-257): their passkey, the
  code their app shows, or a recovery code, and a new password too when many wrong codes came after their
  password since a correct one. After a person who manages people removed their factors, where
  the installation sends no mail, it asks for that person's code and a new password instead. The
  page posts to `EhosWeb.PersonSessionController`, which starts the session. The browser holds
  only the mark the password left, which opens nothing. The page names the attempt it is for, so
  one left open answers for no sign-in that started after it.
  """
  use EhosWeb, :controller

  alias Ehos.Accounts

  @doc "`GET /people/second-factor`: the question, or the log-in page once its time ended."
  @spec new(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def new(conn, _params) do
    case question(conn) do
      {:ok, question} ->
        page(conn, question, Phoenix.Component.to_form(%{}, as: "person"))

      {:error, :expired} ->
        conn
        |> put_flash(
          :error,
          "The time to enter a code ended, or your account changed. Sign in again."
        )
        |> redirect(to: ~p"/people/log-in")
    end
  end

  @doc """
  Answers the form of the question again, 422, with why its new password is refused beside each
  field (D-261). The code was not checked.
  """
  @spec refused_password(Plug.Conn.t(), Ecto.Changeset.t()) :: Plug.Conn.t()
  def refused_password(conn, changeset) do
    case question(conn) do
      {:ok, question} ->
        conn
        |> put_status(:unprocessable_entity)
        |> page(question, Phoenix.Component.to_form(changeset, as: "person"))

      {:error, :expired} ->
        new(conn, %{})
    end
  end

  @doc "What the browser's mark asks for now, as `Ehos.Accounts.second_factor_question/1` says."
  @spec question(Plug.Conn.t()) ::
          {:ok, %{person: Accounts.Person.t(), ask: atom(), new_password: boolean()}}
          | {:error, :expired}
  def question(conn) do
    pending = get_session(conn, :second_factor) || %{}
    Accounts.second_factor_question(pending["mark"])
  end

  @doc """
  Whether `attempt`, which the page posts, is the sign-in that waits in this browser now. False once
  another password started one, perhaps of another person: the page still names the first. True
  when none waits, which `question/1` answers.
  """
  @spec current_attempt?(Plug.Conn.t(), term()) :: boolean()
  def current_attempt?(conn, attempt) do
    case get_session(conn, :second_factor) do
      nil -> true
      # A mark from before attempts had names, which works for the rest of its 10 minutes.
      pending -> (pending["attempt"] || "") == (attempt || "")
    end
  end

  defp page(conn, %{person: person, ask: ask, new_password: new_password}, form) do
    kinds = Accounts.second_factor_kinds(person)

    conn
    |> put_view(html: EhosWeb.SecondFactorHTML)
    |> render(:page,
      person: person,
      attempt: get_session(conn, :second_factor)["attempt"],
      ask: ask,
      new_password: new_password,
      passkey: ask == :second_factor and :passkey in kinds,
      phone: :totp in kinds,
      form: form
    )
  end
end
