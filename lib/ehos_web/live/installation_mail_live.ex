defmodule EhosWeb.InstallationMailLive do
  @moduledoc """
  The installation's tab Mail (D-223, D-230), at `/installation/mail`: the applications that ask
  to send mail, for whoever holds `ehos.mail.manage` at the platform, who agrees how far each may,
  per environment, or withdraws it (D-140).

  It opens, as the installation does, to whoever holds a platform capability at any scope. A
  person who does not manage mail goes to the installation's Overview, as the tab is not theirs.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, capability: :platform_capabilities, scope: :anywhere

  import EhosWeb.InstallationComponents

  on_mount {EhosWeb.ObjectHooks, :installation}

  alias Ehos.Applications.EhosYaml.Mail
  alias Ehos.Mail.Agreements, as: MailAgreements

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.installation_frame object={@object} active="mail" />
      <.mail_requests :if={@mail_requests != nil} requests={@mail_requests} />
    </Layouts.app>
    """
  end

  attr :requests, :list, required: true

  # D-140: an agreement is given only to what an application asks, and listed until it is
  # withdrawn. Agreeing to some of its reply domains only is done through EHOS's API.
  defp mail_requests(assigns) do
    ~H"""
    <.table_card id="mail-requests" title="Applications sending mail" count={length(@requests)}>
      <:description>
        These applications ask to send mail through EHOS. Each row is one application in one
        environment. An application asks to send to the people of the company only, or to any
        address. Through EHOS, it sends only as far as its mail agreement allows, and only while
        its deployment still asks.
      </:description>
      <:empty>
        No application asks to send mail. A row shows here when a deployment asks to send mail
        through EHOS.
      </:empty>
      <.table id="mail" rows={@requests} row_id={&"mail-#{key(&1)}"}>
        <:col :let={request} label="Application">
          <span class="font-mono">{request.application.name}</span>
        </:col>
        <:col :let={request} label="Environment">{request.environment.name}</:col>
        <:col :let={request} label="Asks">
          {if request.asks, do: asked(request.asks), else: "No longer asks"}
        </:col>
        <:col :let={request} label="Agreement">
          <%= if request.agreement do %>
            <.badge kind={:accent}>{request.agreement.level}</.badge>
            <span class="mt-1 block text-fg-tertiary">
              {agreed(request.agreement)}{if request.by, do: ", by #{request.by}"}
            </span>
          <% else %>
            <.badge kind={:neutral}>No mail agreement</.badge>
          <% end %>
        </:col>
        <:col :let={request} label="">
          <div class="flex flex-wrap gap-2">
            <.button
              :if={request.asks}
              id={"mail-agree-#{key(request)}"}
              phx-click="mail_agree"
              phx-value-application={request.application.id}
              phx-value-environment={request.environment.id}
              phx-value-level={request.asks.level}
            >
              Agree to request
            </.button>
            <.button
              :if={request.asks && request.asks.level == :external}
              id={"mail-agree-internal-#{key(request)}"}
              phx-click="mail_agree"
              phx-value-application={request.application.id}
              phx-value-environment={request.environment.id}
              phx-value-level="internal"
            >
              Agree to people only
            </.button>
            <.button
              :if={request.agreement}
              id={"mail-withdraw-#{key(request)}"}
              phx-click="mail_withdraw"
              phx-value-application={request.application.id}
              phx-value-environment={request.environment.id}
            >
              Withdraw mail agreement
            </.button>
          </div>
        </:col>
      </.table>
    </.table_card>
    """
  end

  # By ids: names joined with a hyphen can be the same for two pairs.
  defp key(request), do: "#{request.application.id}-#{request.environment.id}"

  defp asked(asks), do: String.capitalize(Mail.asked(struct!(Mail, asks)))

  defp agreed(%{level: level, reply_domains: domains}),
    do: Mail.asked(%Mail{level: level, reply_domains: domains})

  @impl true
  def mount(_params, _session, socket),
    do: {:ok, socket |> assign(:page_title, "Mail") |> assign_mail() |> overview_unless_theirs()}

  # Only someone who holds ehos.mail.manage at the platform is shown the requests; agreeing asks
  # again.
  defp assign_mail(socket) do
    case MailAgreements.requests(socket.assigns.current_scope) do
      {:ok, requests} -> assign(socket, :mail_requests, requests)
      {:error, :forbidden} -> assign(socket, :mail_requests, nil)
    end
  end

  # D-140: agreeing as asked takes the level shown and every reply domain asked; to people only,
  # the domains too. What the deployment that sends asks is read again, so a request that changed
  # since the page was drawn is decided against what it asks now.
  @impl true
  def handle_event(
        "mail_agree",
        %{"application" => application, "environment" => environment} = params,
        socket
      ) do
    scope = socket.assigns.current_scope

    {:ok, requests} =
      with {:error, :forbidden} <- MailAgreements.requests(scope), do: {:ok, []}

    domains =
      Enum.find_value(requests, [], fn request ->
        (request.application.id == application and request.environment.id == environment and
           request.asks) && request.asks.reply_domains
      end)

    decided(
      socket,
      MailAgreements.agree(scope, application, environment, %{
        level: params["level"],
        reply_domains: domains
      }),
      "You gave the mail agreement."
    )
  end

  def handle_event(
        "mail_withdraw",
        %{"application" => application, "environment" => environment},
        socket
      ) do
    result = MailAgreements.withdraw(socket.assigns.current_scope, application, environment)

    decided(
      socket,
      result,
      "You withdrew the mail agreement. EHOS refuses the next message of the application."
    )
  end

  # D-39: an event without its ids, as a crafted one can be, changes nothing.
  def handle_event(_event, _params, socket), do: {:noreply, socket}

  # Someone who no longer holds ehos.mail.manage goes to the overview, with what was decided.
  defp decided(socket, result, done) do
    socket = assign_mail(socket)

    socket =
      case result do
        {:ok, _agreement} -> put_flash(socket, :info, done)
        {:error, reason} -> put_flash(socket, :error, mail_refusal(reason))
      end

    {:noreply, overview_unless_theirs(socket)}
  end

  defp overview_unless_theirs(%{assigns: %{mail_requests: nil}} = socket),
    do: push_navigate(socket, to: ~p"/installation")

  defp overview_unless_theirs(socket), do: socket

  @doc """
  What Installation › Mail says of a refused mail agreement, its change or its withdrawal
  (D-140), which EHOS's API says too (`EhosWeb.AgreementController`).
  """
  @spec mail_refusal(atom()) :: String.t()
  def mail_refusal(:forbidden),
    do:
      "You cannot agree how far an application can send mail. " <>
        "Ask a person who manages role bindings for a role that grants ehos.mail.manage."

  def mail_refusal(:not_found),
    do: "That application, environment or agreement no longer exists."

  def mail_refusal(:not_requested),
    do: "That application no longer asks to send mail there."

  def mail_refusal(:wider_than_asked),
    do:
      "What that application asks now is to write to the people of the company only. " <>
        "EHOS gives a wider agreement after its request asks for any address."

  def mail_refusal(:domain_not_asked),
    do: "That application does not name all of those reply domains there."

  def mail_refusal(:invalid),
    do: "A mail agreement names a level, internal or external, and at most 8 reply domains."
end
