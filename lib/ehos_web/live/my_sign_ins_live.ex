defmodule EhosWeb.MySignInsLive do
  @moduledoc """
  The tab Sign-ins of a person's account (D-223, D-230), at `/account/sign-ins`: the terminals
  they signed in with `ehosctl login` and, for a person who may open the console, their sign-ins
  from AI assistants. The person signs out a terminal or ends a sign-in here
  (`EhosWeb.PersonLive.Settings.SignIns`). It opens only in sudo mode, a recent log-in, as
  Profile does, to anyone signed in (D-131).
  """

  use EhosWeb, :live_view

  on_mount {EhosWeb.PersonAuth, :require_sudo_mode}
  on_mount {EhosWeb.ObjectHooks, :account}

  import EhosWeb.AccountComponents

  alias EhosWeb.PersonLive.Settings.SignIns

  @impl true
  def render(assigns) do
    ~H"""
    <%!-- D-131: someone who may not open the console gets their sign-ins bare, with a way back to
    their applications and out, as on their home page. --%>
    <Layouts.app
      flash={@flash}
      current_scope={if(@console?, do: @current_scope)}
      navigation={@navigation}
      log_in={@console?}
    >
      <p :if={!@console?} class="flex gap-5 text-sm">
        <.link id="your-applications" navigate={~p"/"} class="underline">Your applications</.link>
        <.link id="log-out" href={~p"/people/log-out"} method="delete" class="underline">
          Sign out
        </.link>
      </p>
      <.account_frame
        object={@object}
        email={@current_scope.person.email}
        active="sign-ins"
      />
      <SignIns.sign_ins
        terminals={@streams.terminals}
        terminal_count={@terminal_count}
        assistant_sign_ins={@streams.assistant_sign_ins}
        assistant_count={@assistant_count}
        console?={@console?}
      />
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {held, socket} = EhosWeb.Authorize.held(socket)

    {:ok,
     socket
     |> assign(:console?, EhosWeb.Authorize.console?(held))
     |> assign(:page_title, "Sign-ins")
     |> SignIns.read()}
  end

  @impl true
  def handle_event("sign_out_terminal", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, SignIns.sign_out_terminal(socket, id)}

  def handle_event("sign_out_terminal", _params, socket), do: {:noreply, socket}

  def handle_event("end_assistant_sign_in", %{"id" => id}, socket) when is_binary(id),
    do: {:noreply, SignIns.end_assistant_sign_in(socket, id)}

  def handle_event("end_assistant_sign_in", _params, socket), do: {:noreply, socket}
end
