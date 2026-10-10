defmodule EhosWeb.APIRefusal do
  @moduledoc """
  How EHOS's API answers a refusal (`docs/refusals.md`, #314): `{"error": "<code>", "message":
  "<sentence>"}`, the code for a program and the sentence for a person, the same sentence the
  console says for that reason. What a caller needs beside it, a manifest's reasons or a
  deployment's state, goes in fields of its own next to them.
  """

  import Plug.Conn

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
  `text`, a reason written as a fragment that starts with the field it is about ("email is
  required"), closed as a sentence with a full stop. The field's name keeps its case.
  """
  @spec sentence(String.t()) :: String.t()
  def sentence(text), do: if(String.ends_with?(text, "."), do: text, else: text <> ".")
end
