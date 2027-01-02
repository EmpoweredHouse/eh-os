defmodule EhosWeb.SecondFactorRequirementLive do
  @moduledoc """
  The installation's tab Second factor (D-257, #2952), at `/installation/second-factor`: whether
  EHOS requires a second factor of everyone, from which day, and how many people have none yet. An
  administrator of the platform sets the day, moves it, or turns the requirement off. After the
  Enterprise license ends, it says how many people the requirement does not cover, and why.

  It needs `ehos.second_factor_requirement.manage` at the platform. `PUT` and `DELETE
  /api/v1/installation/second-factor-requirement` do the same, through `Ehos.RequiredSecondFactor`,
  which checks and records each decision. While the Enterprise license does not turn on
  `required_second_factor`, the card says why (D-247) and stops the button that turns the
  requirement on; moving the day and turning it off stay, and an earlier day is refused with the
  same sentence.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, "ehos.second_factor_requirement.manage"

  import EhosWeb.InstallationComponents
  import EhosWeb.LicenseComponents

  on_mount {EhosWeb.ObjectHooks, :installation}

  alias Ehos.Accounts
  alias Ehos.Licensing
  alias Ehos.Licensing.Features
  alias Ehos.RequiredSecondFactor
  alias EhosWeb.EnterpriseRequired

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.installation_frame object={@object} active="second-factor" />

      <.section id="second-factor-requirement" title="Two-factor authentication (2FA) for everyone">
        <:description>
          If EHOS requires 2FA of everyone, each person needs a passkey or a code from an
          authenticator app to sign in. Until the day you set, EHOS asks each person without 2FA
          to set it up, by mail and at each sign-in. From that day, a person without 2FA can only
          set it up.
        </:description>

        <.enterprise_off
          :let={stop}
          id="required-second-factor-off"
          feature={Features.required_second_factor()}
          manages={@manages}
        >
          <div class="space-y-4">
            <p id="requirement-state" class="text-sm">
              <%= cond do %>
                <% is_nil(@reading.starts_on) -> %>
                  EHOS does not require 2FA. Each person can set it up for their own account.
                <% !@reading.started -> %>
                  EHOS does not require 2FA. The Enterprise license ended on {day(@reading.lapsed_on)}, before the first day, {day(
                    @reading.starts_on
                  )}.
                <% @reading.in_force and @reading.lapsed_on -> %>
                  EHOS requires 2FA since {day(@reading.starts_on)} of the people it still covers.
                <% @reading.in_force -> %>
                  EHOS requires 2FA of everyone since {day(@reading.starts_on)}.
                <% true -> %>
                  EHOS requires 2FA of everyone from {day(@reading.starts_on)}.
              <% end %>
            </p>

            <p :if={@reading.lapsed_on} id="requirement-not-covered" class="text-sm">
              {not_covered(@reading)}
            </p>

            <p id="without-second-factor" class="text-sm">
              {without(@reading.without_second_factor)}
              <.link navigate={~p"/people"} class="underline">See who on the page People</.link>
            </p>

            <.notice :if={!@own_factor} id="own-second-factor-first" class="flex gap-3">
              <.icon name="hero-exclamation-triangle" class="size-5 shrink-0 text-fg-tertiary" />
              <p>
                Set up 2FA for your own account before you set a day, so that the requirement does not stop you.
                <.link navigate={~p"/account/second-factor"} class="underline">
                  Set up 2FA
                </.link>
              </p>
            </.notice>

            <div
              id="requirement-day"
              class="space-y-3 rounded-lg border border-line-faint bg-surface-1 p-4"
            >
              <h3 class="text-sm font-medium text-fg">
                {if @reading.starts_on, do: "Move the first day", else: "Set the first day"}
              </h3>
              <p class="text-sm">
                When you {if @reading.starts_on, do: "move", else: "set"} the day, EHOS sends mail to each person the requirement covers who has no 2FA yet.
              </p>
              <.form for={@form} id="requirement-form" phx-submit="require" class="form-row">
                <.input
                  field={@form[:starts_on]}
                  type="date"
                  label="First day, UTC"
                  min={Date.to_iso8601(@today)}
                  required
                />
                <%= if is_nil(@reading.starts_on) do %>
                  <.button id="require-submit" variant="primary" {stop}>
                    Require 2FA
                  </.button>
                <% else %>
                  <.button id="move-submit" variant="primary">Move the first day</.button>
                <% end %>
              </.form>
            </div>

            <div
              :if={@reading.starts_on}
              id="requirement-off"
              class="space-y-3 rounded-lg border border-line-faint bg-surface-1 p-4"
            >
              <h3 class="text-sm font-medium text-fg">Turn the requirement off</h3>
              <p class="text-sm">
                If you turn the requirement off, people without 2FA can sign in with a password or a link alone.
              </p>
              <.button
                id="turn-off"
                variant="danger"
                phx-click="turn_off"
                data-confirm="Turn the requirement off? People without 2FA can then sign in with a password or a link alone."
              >
                Turn the requirement off
              </.button>
            </div>
          </div>
        </.enterprise_off>
      </.section>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    scope = socket.assigns.current_scope

    {:ok,
     socket
     |> assign(:page_title, "Two-factor authentication (2FA)")
     |> assign(:manages, Licensing.manages?(scope))
     |> assign(:own_factor, Accounts.second_factor?(scope.person))
     |> assign(:today, DateTime.to_date(Ehos.Clock.current().utc_now()))
     |> read()}
  end

  defp read(socket) do
    reading = RequiredSecondFactor.show(socket.assigns.current_scope)
    starts_on = reading.starts_on && Date.to_iso8601(reading.starts_on)

    socket
    |> assign(:reading, reading)
    |> assign(:form, to_form(%{"starts_on" => starts_on}, as: "requirement"))
  end

  @impl true
  def handle_event("require", %{"requirement" => %{"starts_on" => starts_on}}, socket) do
    case RequiredSecondFactor.require_from(socket.assigns.current_scope, starts_on) do
      {:ok, %{starts_on: day}} ->
        {:noreply,
         socket
         |> put_flash(
           :info,
           "EHOS requires two-factor authentication (2FA) of everyone from #{day(day)}."
         )
         |> read()}

      {:error, refusal} ->
        {:noreply, put_flash(socket, :error, refused(refusal, socket.assigns.manages))}
    end
  end

  def handle_event("turn_off", _params, socket) do
    case RequiredSecondFactor.turn_off(socket.assigns.current_scope) do
      {:ok, _reading} ->
        {:noreply,
         socket
         |> put_flash(
           :info,
           "EHOS no longer requires two-factor authentication (2FA) of everyone."
         )
         |> read()}

      {:error, refusal} ->
        {:noreply, put_flash(socket, :error, refused(refusal, socket.assigns.manages))}
    end
  end

  def handle_event(_event, _params, socket), do: {:noreply, socket}

  # A flash shows plain text, so the command loses the backquotes that the API and
  # docs/refusals.md give it; the notice above the form shows it as code.
  defp refused({:enterprise_required, refused}, manages),
    do: refused |> EnterpriseRequired.sentence(manages) |> String.replace("`", "")

  defp refused(refusal, _manages), do: refusal(refusal)

  @doc """
  The sentence for a refusal of `Ehos.RequiredSecondFactor` other than `enterprise_required`,
  which the console and EHOS's API both say (`docs/refusals.md`).
  """
  @spec refusal(:no_second_factor | :date_passed | :missing_capability) :: String.t()
  def refusal(:no_second_factor),
    do:
      "EHOS did not set the day. Your account has no two-factor authentication (2FA), and the requirement would stop you. Set up 2FA on the tab 2FA of your account first."

  def refusal(:date_passed),
    do: "EHOS did not set the day. The day has passed. Choose today or a later day."

  def refusal(:missing_capability),
    do:
      "Reading and changing the requirement of two-factor authentication (2FA) needs ehos.second_factor_requirement.manage. Ask an administrator of EHOS."

  defp without(0), do: "Every person the requirement covers has 2FA."
  defp without(1), do: "1 person the requirement covers has no 2FA yet."
  defp without(n), do: "#{n} people the requirement covers have no 2FA yet."

  # D-257 (#2961): after the license ends, the requirement covers only the people whose accounts
  # existed then; the administrator reads how many it leaves out, and why.
  defp not_covered(%{started: false, not_covered: n}),
    do: "The requirement covers none of the #{people(n)} who can sign in. " <> renewal()

  defp not_covered(%{lapsed_on: day, not_covered: n}),
    do:
      "The Enterprise license ended on #{day(day)}. The requirement covers only the people " <>
        "whose accounts existed then. It does not cover #{people(n)} who joined later. " <>
        renewal()

  defp people(1), do: "1 person"
  defp people(n), do: "#{n} people"

  defp renewal,
    do:
      "A new Enterprise license covers everyone again, and gives each person it adds at least " <>
        "#{Accounts.second_factor_renewal_days()} days to set up 2FA."

  defp day(date), do: Calendar.strftime(date, "%-d %B %Y")
end
