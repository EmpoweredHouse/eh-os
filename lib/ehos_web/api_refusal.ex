defmodule EhosWeb.APIRefusal do
  @moduledoc """
  Answers a refusal from EHOS's API (`docs/refusals.md`): `{"error": "<code>", "message":
  "<sentence>"}`, the code for a program and the sentence for a person, the same sentence the
  console says for that reason. What a caller needs beside it, a manifest's reasons or a
  deployment's state, goes in fields of its own next to them.
  """

  import Plug.Conn

  alias Ehos.Accounts.Scope
  alias EhosWeb.EnterpriseRequired

  @doc """
  Answers `conn` with `status` and the refusal `code`, said as `message`, and `extra` beside them.
  """
  @spec refuse(Plug.Conn.t(), Plug.Conn.status(), atom() | String.t(), String.t(), map()) ::
          Plug.Conn.t()
  def refuse(conn, status, code, message, extra \\ %{}) do
    conn
    |> put_status(status)
    |> Phoenix.Controller.json(Map.merge(extra, %{error: code, message: message}))
  end

  @doc """
  Answers a changeset's errors: `invalid`, a sentence naming each field and what is wrong with it,
  and the errors by field as `fields`.
  """
  @spec refuse_changeset(Plug.Conn.t(), Plug.Conn.status(), Ecto.Changeset.t()) :: Plug.Conn.t()
  def refuse_changeset(conn, status, %Ecto.Changeset{} = changeset) do
    # One pass: a value a person sent that looks like `%{count}` is not read again (#1227).
    fields = Ecto.Changeset.traverse_errors(changeset, &EhosWeb.Forms.message/1)

    said =
      Enum.map_join(fields, "; ", fn {field, messages} ->
        "#{field} #{Enum.join(messages, ", ")}"
      end)

    refuse(conn, status, :invalid, "Some fields do not fit: #{said}.", %{fields: fields})
  end

  @doc """
  Answers that the Enterprise feature in `refused` is off (D-247): 409, `enterprise_required`, the
  feature's name and its state beside the code, and the console's sentence for that state, with
  the next step for a caller who may install a license when `scope` holds
  `ehos.license.manage`.
  """
  @spec enterprise_required(Plug.Conn.t(), Ehos.Licensing.enterprise_required(), Scope.t() | nil) ::
          Plug.Conn.t()
  def enterprise_required(conn, refused, scope) do
    message = EnterpriseRequired.sentence(refused, Ehos.Licensing.manages?(scope))

    refuse(conn, :conflict, :enterprise_required, message, %{
      feature: refused.feature,
      state: refused.state
    })
  end

  @doc """
  Answers that the caller made too many calls, as `docs/refusals.md` says: 429, `Retry-After`
  with the wait in whole seconds, and a sentence that says the wait.
  """
  @spec too_many_calls(Plug.Conn.t(), pos_integer()) :: Plug.Conn.t()
  def too_many_calls(conn, seconds) do
    conn
    |> put_resp_header("retry-after", Integer.to_string(seconds))
    |> refuse(
      :too_many_requests,
      :too_many_calls,
      "Too many calls. Try again in #{EhosWeb.Duration.seconds(seconds)}."
    )
  end

  @doc """
  `text`, a reason written as a fragment that starts with the field it is about ("email is
  required"), closed as a sentence with a full stop. The field's name keeps its case.
  """
  @spec sentence(String.t()) :: String.t()
  def sentence(text), do: if(String.ends_with?(text, "."), do: text, else: text <> ".")
end
