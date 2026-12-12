defmodule EhosWeb.SystemSettingsLive do
  @moduledoc """
  Shows and keeps the settings of the console in this browser, apart from the account's
  (`EhosWeb.PersonLive.Settings`): the colour theme, which `priv/static/js/theme.js` keeps in
  `localStorage`, so it follows the browser rather than the person. Account › Profile has the same
  row; this page, under the same tab, shows it without the recent log-in that Profile asks for. It
  needs no capability; as on the account's settings, someone who may not open the console gets it
  bare (D-131).
  """

  use EhosWeb, :live_view

  on_mount {EhosWeb.ObjectHooks, :account}

  import EhosWeb.AccountComponents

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
      <.account_frame object={@object} email={@current_scope.person.email} active="profile" />

      <.section id="theme" title="Theme">
        <:description>
          Choose the colours of the console: those of your system, light or dark. The choice
          applies on this device only, and does not follow your account. If you choose your
          system, the console changes when your system changes.
        </:description>
        <Layouts.theme_toggle />
      </.section>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    {held, socket} = EhosWeb.Authorize.held(socket)

    {:ok, assign(socket, console?: EhosWeb.Authorize.console?(held), page_title: "Theme")}
  end
end
