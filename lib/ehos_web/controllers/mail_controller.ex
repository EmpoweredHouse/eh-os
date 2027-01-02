defmodule EhosWeb.MailController do
  @moduledoc """
  `POST /api/v1/mail`: an application's workload sends mail through EHOS (D-140), as
  `Ehos.Mail.send_mail/2` decides, sends and records. Only a workload's credential reaches it
  (`EhosWeb.Plugs.APIAuth`, `workloads: true`); a person's is refused there, by the context, and
  recorded.

  200 `{"messages": [...]}`, one per recipient in the order given, each `sent`, its `message_id`,
  and `relay_response` or `reason`. A refusal is `{"error", "message", "reasons"}`: 403
  `forbidden`, `not_agreed` or `beyond_agreement`, 409 `idempotency_key_in_progress` or
  `idempotency_key_abandoned`, 422 `invalid` or `idempotency_key_reused`, 429 `too_many_messages`,
  503 `mail_disabled`.

  An `Idempotency-Key` header names the call (D-147): a repeat with it answers what the first call
  sent, and sends nothing.
  """

  use EhosWeb, :controller

  import EhosWeb.APIRefusal, only: [refuse: 5]

  alias Ehos.Mail

  @statuses %{
    forbidden: :forbidden,
    not_agreed: :forbidden,
    beyond_agreement: :forbidden,
    invalid: :unprocessable_entity,
    too_many_messages: :too_many_requests,
    mail_disabled: :service_unavailable,
    idempotency_key_reused: :unprocessable_entity,
    idempotency_key_in_progress: :conflict,
    idempotency_key_abandoned: :conflict
  }

  @messages %{
    forbidden: "Only an application's workload sends mail through EHOS.",
    not_agreed:
      "This application cannot send mail here now. No mail agreement is given for it, or no " <>
        "active deployment of it here asks for mail. Someone who holds ehos.mail.manage gives " <>
        "the mail agreement on the Installation page.",
    beyond_agreement: "The mail agreement here does not allow this message.",
    invalid: "The message is not one EHOS sends.",
    too_many_messages: "This application has sent the messages it may send today.",
    mail_disabled: "This installation sends no mail.",
    idempotency_key_reused: "This Idempotency-Key named another message.",
    idempotency_key_in_progress:
      "The call that used this Idempotency-Key first is still sending. Try again shortly.",
    idempotency_key_abandoned:
      "The call that used this Idempotency-Key first never ended. Which of its messages were " <>
        "sent is not known; a new key sends them all again."
  }

  @doc "Sends the message, one to each recipient."
  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, params) do
    message = Map.drop(params, ["format"])

    case Mail.send_mail(conn.assigns.current_scope, message, idempotency_key: key(conn)) do
      {:ok, results} ->
        json(conn, %{messages: results})

      {:error, reason, reasons} ->
        refuse(conn, Map.fetch!(@statuses, reason), reason, Map.fetch!(@messages, reason), %{
          reasons: reasons
        })
    end
  end

  # D-147: none, the one given, or a list `Ehos.Mail` refuses when the header is given twice.
  defp key(conn) do
    case get_req_header(conn, "idempotency-key") do
      [] -> nil
      [key] -> key
      keys -> keys
    end
  end
end
