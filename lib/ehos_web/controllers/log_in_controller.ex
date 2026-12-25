defmodule EhosWeb.LogInController do
  @moduledoc """
  Shows the log-in page and asks for the sign-in link that its form asks for. It is the page a
  visitor gets, whoever the browser is signed in as, and at `/people/reauthenticate` the page that
  asks a signed-in person to sign in again. `EhosWeb.PersonSessionController` signs the person in.
  """
  use EhosWeb, :controller

  alias Ehos.Accounts
  alias Ehos.Accounts.Scope
  alias Ehos.Mailer
  alias Ehos.SignIn.{AssistantClients, Client}
  alias EhosWeb.{Navigation, SignInController}

  @doc "`GET /people/log-in`: the log-in page."
  @spec new(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def new(conn, params), do: page(conn, params, false)

  @doc """
  `GET /people/reauthenticate`: asks a signed-in person to sign in again. Whoever comes here with
  nobody signed in logs in.
  """
  @spec reauthenticate(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def reauthenticate(%{assigns: %{current_scope: nil}} = conn, _params),
    do: redirect(conn, to: ~p"/people/log-in")

  def reauthenticate(conn, params), do: page(conn, params, true)

  @doc """
  `POST /people/log-in/link`: mails a sign-in link to the address, when it is someone's. An address
  that is missing, or is not text, is asked for as one nobody has.
  """
  # D-36: an installation without SMTP says it cannot mail, rather than promising a link that never
  # comes. Neither answer discloses whether the address belongs to anyone.
  @spec request_link(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def request_link(conn, params) do
    if Mailer.enabled?() do
      scope = conn.assigns.current_scope
      email = email(params)
      url = &url(~p"/people/log-in/#{&1}")

      # D-163, #1320: asked for apart from this request, so the time of the answer does not say
      # whether the address is someone's.
      :ok = EhosWeb.LinkRequests.start(fn -> Accounts.request_login_link(scope, email, url) end)

      conn
      |> put_flash(:info, "If EHOS knows this email address, it sends a sign-in link to it now.")
      |> redirect(to: path(conn))
    else
      conn
      |> put_flash(
        :error,
        "This installation does not send email. " <>
          "Ask the installation administrator for a sign-in link."
      )
      |> redirect(to: path(conn))
    end
  end

  @doc "The address that a form's `params` give, or `nil` when they give none."
  @spec email(map()) :: term()
  def email(%{"person" => %{"email" => email}}), do: email
  def email(_malformed), do: nil

  @doc """
  The page to go back to when a form of the log-in page is refused or answered (#832): the one that
  asks a signed-in person to sign in again, when the form is from there. Someone whose session
  ended meanwhile has nothing to re-authenticate, and logs in.
  """
  @spec path(Plug.Conn.t()) :: String.t()
  def path(%{params: %{"from" => "reauthenticate"}, assigns: %{current_scope: %Scope{}}}),
    do: ~p"/people/reauthenticate"

  def path(_conn), do: ~p"/people/log-in"

  defp page(conn, params, reauthenticate?) do
    scope = conn.assigns.current_scope
    link_refused = params["link"] == "refused"
    return_to = get_session(conn, :person_return_to)
    pending = SignInController.pending_sign_in(return_to, get_session(conn, :sign_in))
    # A log-in made here returns to the sign-in in progress, whatever sent the person here: the
    # page is that sign-in's.
    reauthenticate = reauthenticate? and is_nil(pending)
    own_email = own_email?(scope, reauthenticate, link_refused, pending)

    email =
      Phoenix.Flash.get(conn.assigns.flash, :email) || if(own_email, do: scope.person.email)

    conn
    |> assign_sign_in(pending, return_to)
    |> render(:page,
      form: Phoenix.Component.to_form(%{"email" => email}, as: "person"),
      navigation: if(reauthenticate, do: Navigation.links(scope.person), else: []),
      reauthenticate: reauthenticate,
      own_email: own_email,
      link_refused: link_refused,
      link_minutes: Accounts.magic_link_validity_in_minutes(),
      invitation_days: Accounts.invitation_validity_in_days(),
      mail: Mailer.enabled?()
    )
  end

  # What the page says of the sign-in in progress, that of an application, a terminal or an assistant.
  defp assign_sign_in(conn, nil, _return_to) do
    Plug.Conn.merge_assigns(conn,
      application: nil,
      assistant: nil,
      why: nil,
      terminal_port: nil,
      program: nil
    )
  end

  defp assign_sign_in(conn, pending, return_to) do
    Plug.Conn.merge_assigns(conn,
      application: application(pending.client_id),
      assistant: assistant(pending.client_id),
      why: pending.why,
      terminal_port: terminal_port(pending.client_id, return_to),
      program: pending.client_id
    )
  end

  # #832: the address is the signed-in person's only where it is they who must log in again: for
  # the console's sensitive actions, or for the sign-in in progress (#179, D-89). Anywhere else,
  # whoever logs in may be someone else, as whoever opened a refused link likely is.
  defp own_email?(nil, _reauthenticate, _link_refused, _pending), do: false
  defp own_email?(_scope, _reauthenticate, true, _pending), do: false
  defp own_email?(_scope, reauthenticate, false, pending), do: reauthenticate or !!pending

  # D-89: the local port the terminal's request returns to, from the request the log-in returns to;
  # D-214: the MCP Inspector's, the same.
  defp terminal_port(client_id, "/oauth/authorize/continue?" <> query) do
    with {:ok, client} <- loopback_client(client_id),
         %{"redirect_uri" => uri} <- URI.decode_query(query),
         true <- Client.loopback_redirect?(client, uri) do
      URI.parse(uri).port
    else
      _other -> nil
    end
  end

  defp terminal_port(_client_id, _return_to), do: nil

  defp loopback_client(client_id) do
    cond do
      client_id == Client.terminal_id() -> {:ok, Client.terminal()}
      client_id == Client.inspector_id() -> {:ok, Client.inspector()}
      true -> :error
    end
  end

  # The application a sign-in is in progress for, from its client. It is not looked up again: the
  # authorization endpoint found it, and decides the request again once the person has signed in,
  # where one EHOS no longer serves is refused on its own page.
  # D-214: a listed AI assistant's client is no application; its URL names it.
  defp application(client_id),
    do: if(AssistantClients.url?(client_id), do: nil, else: Client.named(client_id))

  defp assistant(client_id), do: if(AssistantClients.url?(client_id), do: client_id)
end
