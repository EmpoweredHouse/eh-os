defmodule EhosWeb.EiRecipientController do
  @moduledoc """
  The recipients of the `ei` role and their keys, through EHOS's API (D-EI): the list, a new
  recipient, a second key and the removals, from `Ehos.EiRecipients`. A refusal answers
  `{"error", "message"}`, with the sentence of `refusal/1`; an Enterprise license that does not
  turn the feature on answers `enterprise_required` (D-247).

  A recipient is `id`; `name`; `clientId`, `recipient:<id>`; `address`, the `ei` role's;
  `pseudonymGeneration`; `lastEnd`, the latest end of every key it ever had; and `keys`, each
  `kid`, `notAfter` and `addedAt`, ISO 8601. Adding a
  recipient or a key answers its key file, `ehos.ei_key/v1`, once and with `Cache-Control:
  no-store`: it holds the private half, which EHOS keeps nowhere.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 4, enterprise_required: 3]

  alias Ehos.EiRecipients
  alias Ehos.EiRecipients.KeyFile
  alias EhosWeb.NamedParts

  @doc "`GET /api/v1/ei-recipients`: the live recipients, by name, with their keys."
  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, _params) do
    case EiRecipients.list(conn.assigns.current_scope) do
      {:ok, recipients} -> json(conn, %{recipients: Enum.map(recipients, &recipient/1)})
      {:error, reason} -> refused(conn, reason)
    end
  end

  @doc """
  `POST /api/v1/ei-recipients`: adds a recipient, `{"name", "expiresInDays"}`; `201` with the key
  file of its first key, once.
  """
  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, params) do
    {asked, conn} = NamedParts.given(conn, params)

    case EiRecipients.add(conn.assigns.current_scope, asked) do
      {:ok, file} -> key_file(conn, file)
      {:error, reason} -> refused(conn, reason)
    end
  end

  @doc "`DELETE /api/v1/ei-recipients/:id`: removes a recipient and refuses its keys; the recipient as it was."
  @spec delete(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def delete(conn, %{"id" => id}) do
    case EiRecipients.remove(conn.assigns.current_scope, id) do
      {:ok, removed} -> json(conn, recipient(removed))
      {:error, reason} -> refused(conn, reason)
    end
  end

  @doc """
  `POST /api/v1/ei-recipients/:id/keys`: adds a second key, `{"expiresInDays"}`; `201` with its
  key file, once.
  """
  @spec add_key(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def add_key(conn, %{"id" => id} = params) do
    {asked, conn} = NamedParts.given(conn, params)

    case EiRecipients.add_key(conn.assigns.current_scope, id, asked) do
      {:ok, file} -> key_file(conn, file)
      {:error, reason} -> refused(conn, reason)
    end
  end

  @doc "`DELETE /api/v1/ei-recipients/:id/keys/:kid`: removes one key; the key as it was."
  @spec remove_key(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def remove_key(conn, %{"id" => id, "kid" => kid}) do
    case EiRecipients.remove_key(conn.assigns.current_scope, id, kid) do
      {:ok, removed} -> json(conn, key(removed))
      {:error, reason} -> refused(conn, reason)
    end
  end

  @doc "What a refusal of `reason` says, and what to do. `EhosWeb.EnterpriseRequired` says the license's."
  @spec refusal(atom()) :: String.t()
  def refusal(:forbidden),
    do:
      "Managing the recipients of the ei role needs ehos.ei_recipient.manage. Ask an " <>
        "administrator of EHOS to do it."

  def refusal(:not_enabled),
    do:
      "This installation does not run the ei role, so a key file has no address to name. Turn " <>
        "the role on with ehosctl install --version <the version that runs> --ei, or with the " <>
        "chart value ei.enabled, then try again."

  def refusal(:invalid),
    do:
      "The request has a field EHOS does not take, or a body EHOS did not read. Send a JSON " <>
        "object with the content type application/json. A new recipient takes name and " <>
        "expiresInDays, and a new key takes expiresInDays."

  def refusal(:invalid_name),
    do:
      "Give the recipient a name of 1 to #{Ehos.Text.max_label()} characters with no line break " <>
        "or control character."

  def refusal(:taken),
    do: "A recipient has this name already. Give another name, or remove that recipient first."

  def refusal(:invalid_expiry),
    do: "A key lives 1 to 365 days. Give expiresInDays as a whole number in that range."

  def refusal(:two_keys),
    do:
      "This recipient has two live keys already. Remove the key it no longer uses, then add " <>
        "the new key."

  def refusal(:not_found),
    do: "EHOS has no such recipient or key. List the recipients to see them."

  defp refused(conn, {:enterprise_required, refused}),
    do: enterprise_required(conn, refused, conn.assigns.current_scope)

  defp refused(conn, reason), do: refuse(conn, status(reason), reason, refusal(reason))

  defp status(:forbidden), do: :forbidden
  defp status(:not_found), do: :not_found
  defp status(reason) when reason in [:taken, :two_keys, :not_enabled], do: :conflict
  defp status(_reason), do: :unprocessable_entity

  # D-EI: the one answer that holds the private half, kept by no cache.
  defp key_file(conn, file) do
    conn
    |> put_resp_header("cache-control", "no-store")
    |> put_status(:created)
    |> json(KeyFile.document(file))
  end

  defp recipient(recipient) do
    %{
      id: recipient.id,
      name: recipient.name,
      clientId: recipient.client_id,
      address: recipient.address,
      pseudonymGeneration: recipient.pseudonym_generation,
      lastEnd: recipient.last_end,
      keys: Enum.map(recipient.keys, &key/1)
    }
  end

  defp key(key), do: %{kid: key.kid, notAfter: key.not_after, addedAt: key.added_at}
end
