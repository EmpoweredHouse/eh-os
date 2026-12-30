defmodule Ehos.EiRecipients.KeyFile do
  @moduledoc """
  The key file of a recipient's key (D-EI): what EHOS answers once when a recipient or a key is
  added, as one JSON document, `ehos.ei_key/v1`, so that connecting a reader is one paste. It holds
  the private half, which EHOS keeps nowhere: `inspect/1` leaves it out, so a crash report or a log
  line that shows the struct does not carry it. `document/1` is the JSON the caller sends.
  """

  alias Ehos.EiRecipients.Recipient

  @derive {Inspect, except: [:private_jwk]}
  @enforce_keys [
    :recipient_id,
    :recipient_name,
    :token_endpoint,
    :role_address,
    :not_after,
    :private_jwk
  ]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          recipient_id: Ecto.UUID.t(),
          recipient_name: String.t(),
          token_endpoint: String.t(),
          role_address: String.t(),
          not_after: DateTime.t(),
          private_jwk: %{String.t() => String.t()}
        }

  @format "ehos.ei_key/v1"

  @doc "The key file as its JSON document: `format`, `recipient`, `clientId`, `tokenEndpoint`, `roleAddress`, `notAfter` and `privateJwk`."
  @spec document(t()) :: map()
  def document(%__MODULE__{} = file) do
    %{
      "format" => @format,
      "recipient" => %{"id" => file.recipient_id, "name" => file.recipient_name},
      "clientId" => Recipient.client_id(file.recipient_id),
      "tokenEndpoint" => file.token_endpoint,
      "roleAddress" => file.role_address,
      "notAfter" => DateTime.to_iso8601(file.not_after),
      "privateJwk" => file.private_jwk
    }
  end
end
