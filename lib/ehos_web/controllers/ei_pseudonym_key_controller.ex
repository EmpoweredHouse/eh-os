defmodule EhosWeb.EiPseudonymKeyController do
  @moduledoc """
  The pseudonym key of the `ei` role, by its fingerprint, through EHOS's API (D-EI), from
  `Ehos.EiReads.pseudonym_key/1` and `Ehos.EiReads.renew_pseudonym_key/2`.

  It answers `pinned` and `pinnedAt`, the fingerprint of the key EHOS takes and since when, and
  `offered` and `offeredAt`, those of another key while EHOS refuses the role's reads for it; each
  null for none. No answer holds a key.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4]

  alias Ehos.EiReads
  alias EhosWeb.EiRecipientController
  alias EhosWeb.NamedParts

  @doc "`GET /api/v1/ei-pseudonym-key`: the key pinned, and another one the role offers."
  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, _params) do
    case EiReads.pseudonym_key(conn.assigns.current_scope) do
      {:ok, key} -> json(conn, key(key))
      {:error, reason} -> refused(conn, reason)
    end
  end

  @doc """
  `POST /api/v1/ei-pseudonym-key`, `{"fingerprint"}`: takes the key the role offers in place of the
  one pinned, and gives every recipient a new pseudonym generation.
  """
  @spec renew(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def renew(conn, params) do
    {asked, conn} = NamedParts.given(conn, params)

    case EiReads.renew_pseudonym_key(conn.assigns.current_scope, asked["fingerprint"]) do
      {:ok, key} -> json(conn, key(key))
      {:error, reason} -> refused(conn, reason)
    end
  end

  @doc "What a refusal says, and what to do, in the console and in EHOS's API."
  @spec refusal(:forbidden | :key_not_offered) :: String.t()
  def refusal(:forbidden), do: EiRecipientController.refusal(:forbidden)

  def refusal(:key_not_offered),
    do:
      "The ei role does not offer a key of this fingerprint now, so EHOS kept the key it has. Read " <>
        "the key again, and accept the fingerprint that it shows as offered."

  defp refused(conn, :forbidden), do: refuse(conn, :forbidden, :forbidden, refusal(:forbidden))

  defp refused(conn, :key_not_offered),
    do: refuse(conn, :conflict, :key_not_offered, refusal(:key_not_offered))

  defp key(key),
    do: %{
      pinned: key.pinned,
      pinnedAt: key.pinned_at,
      offered: key.offered,
      offeredAt: key.offered_at
    }
end
