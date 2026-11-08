defmodule EhosWeb.SystemSettingsLive do
  @moduledoc """
  Shows and keeps the settings of the console in this browser, apart from the account's
  (`EhosWeb.PersonLive.Settings`): for now the colour theme, which `priv/static/js/theme.js` keeps
  in `localStorage`, so it follows the browser rather than the person. It needs no capability; as
  on the account's settings, someone who may not open the console gets it bare (D-131).
  """

  use EhosWeb, :live_view

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_scope={if(@console?, do: @current_scope)}
      navigation={@navigation}
      log_in={@console?}
      theme_toggle={false}
    >
      <%!-- As on the account's settings, a way back to their applications and out. --%>
      <p :if={!@console?} class="flex gap-5 text-sm">
        <.link id="your-applications" navigate={~p"/"} class="underline">Your applications</.link>
        <.link id="log-out" href={~p"/people/log-out"} method="delete" class="underline">
          Sign out
        </.link>
      </p>
      <.header>
        System settings
        <:subtitle>
          How the console looks in this browser. These settings stay on this device. They do not
          follow your account.
        </:subtitle>
      </.header>

      <.section id="theme" title="Theme">
        <:description>
          The colours of the console: those of your system, light or dark. If you choose your
          system, the console changes when your system changes.
        </:description>
        <Layouts.theme_toggle />
      </.section>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    console? = Ehos.Authority.console?(socket.assigns.current_scope.person)
    {:ok, assign(socket, console?: console?, page_title: "System settings")}
  end
end
