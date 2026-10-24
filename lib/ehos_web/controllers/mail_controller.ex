defmodule EhosWeb.MailController do
  @moduledoc """
  `POST /api/v1/mail`: an application's workload sends mail through EHOS (D-140), as
  `Ehos.Mail.send_mail/2` decides, sends and records. Only a workload's credential reaches it
  (`EhosWeb.Plugs.APIAuth`, `workloads: true`); a person's is refused there, by the context, and
  recorded.

  200 `{"messages": [...]}`, one per recipient in the order given, each `sent`, its `message_id`,
  and `relay_response` or `reason`. A refusal is `{"error", "message", "reasons"}`: 403
  `forbidden`, `not_agreed` or `beyond_agreement`, 422 `invalid`, 429 `too_many_messages`, 503
  `mail_disabled`.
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
    mail_disabled: :service_unavailable
  }

  @messages %{
    forbidden: "Only an application's workload sends mail through EHOS.",
    not_agreed:
      "No mail agreement is in force for this application here. Someone who holds " <>
        "ehos.mail.manage gives one on the Installation page.",
    beyond_agreement: "The mail agreement here does not allow this message.",
    invalid: "The message is not one EHOS sends.",
    too_many_messages: "This application has sent the messages it may send today.",
    mail_disabled: "This installation sends no mail."
  }

  @doc "Sends the message, one to each recipient."
  def create(conn, params) do
    message = Map.drop(params, ["format"])

    case Mail.send_mail(conn.assigns.current_scope, message) do
      {:ok, results} ->
        json(conn, %{messages: results})

      {:error, reason, reasons} ->
        refuse(conn, Map.fetch!(@statuses, reason), reason, Map.fetch!(@messages, reason), %{
          reasons: reasons
        })
    end
  end
end
