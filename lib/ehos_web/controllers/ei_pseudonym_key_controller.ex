defmodule EhosWeb.EiPseudonymKeyController do
  @moduledoc """
  The pseudonym key of the `ei` role, by its fingerprint, through EHOS's API (D-EI), from
  `Ehos.EiReads.pseudonym_key/1` and `Ehos.EiReads.renew_pseudonym_key/2`.

  It answers `pinned` and `pinnedAt`, the fingerprint of the key EHOS takes and since when, and
  `offered` and `offeredAt`, those of another key when EHOS refused the last read for it; each null
  for none. `acceptable` says whether that key can be accepted: one that was replaced before cannot.
  No answer holds a key.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4]

  alias Ehos.EiReads
  alias EhosWeb.EiRecipientController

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
    case EiReads.renew_pseudonym_key(conn.assigns.current_scope, params["fingerprint"]) do
      {:ok, key} -> json(conn, key(key))
      {:error, reason} -> refused(conn, reason)
    end
  end

  @doc "What a refusal says, and what to do, in the console and in EHOS's API."
  @spec refusal(:forbidden | :key_not_offered) :: String.t()
  def refusal(:forbidden), do: EiRecipientController.refusal(:forbidden)

  def refusal(:key_not_offered),
    do:
      "EHOS kept the key it has. The ei role did not offer a key of this fingerprint at the last " <>
        "read, or EHOS replaced that key before. Read the key again to see what the role offers."

  defp refused(conn, :forbidden), do: refuse(conn, :forbidden, :forbidden, refusal(:forbidden))

  defp refused(conn, :key_not_offered),
    do: refuse(conn, :conflict, :key_not_offered, refusal(:key_not_offered))

  defp key(key),
    do: %{
      pinned: key.pinned,
      pinnedAt: key.pinned_at,
      offered: key.offered,
      offeredAt: key.offered_at,
      acceptable: key.acceptable?
    }
end
