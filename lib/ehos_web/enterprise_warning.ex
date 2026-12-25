defmodule EhosWeb.EnterpriseWarning do
  @moduledoc """
  The warning before the Enterprise license ends, and for 30 days after it ended (D-247): the
  banner every person sees on the console's pages, and its words, which the License page and
  EHOS's API take too.

  EHOS's API sends the same warning as a header on each answer to a person's credential
  (`headers/3`).

  As an `on_mount` hook of the console's `live_session`, it reads once, when the view mounts,
  the banner for the person (`Ehos.Licensing.banner/2`), which holds whether they may install a
  license and leaves out the warning they closed. It assigns it as `@enterprise_banner`, which
  the console's layout draws (`EhosWeb.Layouts.console/1`). It also takes the event that closes
  the banner: the server closes the warning it reads itself, never one the event names, and
  refuses one that may not be closed. A person's account pages are in another `live_session`,
  so they show no banner, and the License page, which says the warning itself, shows none.
  """

  use EhosWeb, :html

  alias Ehos.Accounts.{Person, Scope}
  alias Ehos.Licensing
  alias EhosWeb.EnterpriseRequired

  @doc false
  @spec on_mount(:default, map() | :not_mounted_at_router, map(), Phoenix.LiveView.Socket.t()) ::
          {:cont, Phoenix.LiveView.Socket.t()}
  def on_mount(:default, _params, _session, socket) do
    scope = socket.assigns[:current_scope]

    {:cont,
     socket
     |> assign(:enterprise_banner, banner(socket.view, scope))
     |> Phoenix.LiveView.attach_hook(:enterprise_warning, :handle_event, &closed/3)}
  end

  # The License page says the warning itself, with what to do there.
  defp banner(EhosWeb.LicenseLive, _scope), do: nil
  defp banner(_view, scope), do: Licensing.banner(scope)

  defp closed("close_enterprise_warning", _params, socket) do
    scope = socket.assigns.current_scope

    socket =
      case Licensing.close_warning(scope) do
        :ok ->
          assign(socket, :enterprise_banner, banner(socket.view, scope))

        {:error, :not_closable} ->
          Phoenix.LiveView.put_flash(
            socket,
            :error,
            "This warning stays until a new Enterprise license is in force."
          )
      end

    {:halt, socket}
  end

  defp closed(_event, _params, socket), do: {:cont, socket}

  @doc """
  Adds to `conn`, an answer of EHOS's API to the credential of `scope`, the header of the warning
  while it holds (D-247): `ehos-enterprise-ends: <date>` in the 30 days before the end, and
  `ehos-enterprise-ended: <date>` in the 30 days after a lapse, each a UTC date. Only a person's
  credential gets one: never a pipeline's, a workload's or an agent's. It reads the warning from
  the licensing node `node` (`Ehos.Licensing.warning/1`) when the answer is sent, so an answer
  that installs a renewal says the renewal's end; what a person closed in the console does not
  count.
  """
  @spec headers(Plug.Conn.t(), Scope.t(), atom() | nil) :: Plug.Conn.t()
  def headers(conn, %Scope{person: %Person{}, workload: nil, deployment_identity: nil}, node),
    do: Plug.Conn.register_before_send(conn, &warned(&1, Licensing.warning(node)))

  def headers(conn, _scope, _node), do: conn

  defp warned(conn, %{state: :ending, date: date}),
    do: Plug.Conn.put_resp_header(conn, "ehos-enterprise-ends", Date.to_iso8601(date))

  defp warned(conn, %{state: :lapsed, date: date}),
    do: Plug.Conn.put_resp_header(conn, "ehos-enterprise-ended", Date.to_iso8601(date))

  defp warned(conn, nil), do: conn

  @doc """
  What the warning says, from its state, its date and its features: before the end, when the
  license ends and what then adds nothing new; after it, the first sentence of
  `enterprise_required` for a lapse (`EhosWeb.EnterpriseRequired`), for one feature or several.
  """
  @spec why(Licensing.warning_reading() | Licensing.lapse_reading()) :: String.t()
  def why(%{state: :ending, date: date, features: features}) do
    "The Enterprise license of this installation ends on #{day(date)}. Then #{labels(features)} #{add(features)} nothing new."
  end

  def why(%{date: date, features: [%{name: name, label: label}]}),
    do: EnterpriseRequired.why(%{state: :lapsed, feature: name, label: label, date: date})

  def why(%{date: date, features: features}) do
    "The Enterprise license ended on #{day(date)}, so #{labels(features)} add nothing new. What they set up still holds."
  end

  @doc """
  What to do about `warning`, for a reader who may install a license when `manages?` is true. The
  License page is named in words; the banner makes it a link.
  """
  @spec next(Licensing.warning_reading() | Licensing.lapse_reading(), boolean()) :: String.t()
  def next(_warning, true = _manages?), do: EnterpriseRequired.renew(true)
  def next(%{state: :ending}, false = _manages?), do: "An administrator of EHOS renews it."
  def next(_lapse, false = _manages?), do: EnterpriseRequired.renew(false)

  @doc "The whole sentence of `warning` for a reader who may install a license when `manages?`."
  @spec sentence(Licensing.warning_reading() | Licensing.lapse_reading(), boolean()) ::
          String.t()
  def sentence(warning, manages?), do: "#{why(warning)} #{next(warning, manages?)}"

  @doc """
  The banner at the top of the console's pages: the warning's words, the way to the License page
  for a person who may install a license, and a button that closes it while it may be closed.
  Within 7 days of the end, and on the day of the lapse, it is drawn as an error.
  """
  attr :banner, :map, default: nil, doc: "`t:Ehos.Licensing.banner/0`, or nil for none"

  @spec banner(map()) :: Phoenix.LiveView.Rendered.t()
  def banner(%{banner: nil} = assigns), do: ~H""

  def banner(assigns) do
    assigns = assign(assigns, warning: assigns.banner.warning, manages: assigns.banner.manages)

    ~H"""
    <section
      id="enterprise-warning"
      aria-label="Enterprise license"
      data-threshold={@warning.threshold}
      class={[
        "flex items-start gap-3 border-b bg-surface-1 px-5 py-3 text-sm sm:px-7",
        if(@warning.closable, do: "border-accent-border", else: "border-error-border")
      ]}
    >
      <.icon
        name={if(@warning.state == :ending, do: "hero-clock", else: "hero-exclamation-triangle")}
        class={"mt-0.5 size-4 shrink-0 " <>
          if(@warning.closable, do: "text-accent-ink", else: "text-error-ink")}
      />
      <div class="min-w-0 flex-1 space-y-1">
        <p id="enterprise-warning-text" class="text-fg">{why(@warning)}</p>
        <p :if={@manages} id="enterprise-warning-install" class="text-fg-secondary">
          Install a new Enterprise license on the <.link
            id="enterprise-warning-license"
            navigate={~p"/installation/license"}
            class="underline"
          >
            License page</.link>, or with <code>ehosctl license install &lt;file&gt;</code>.
        </p>
        <p :if={!@manages} id="enterprise-warning-ask" class="text-fg-secondary">
          {next(@warning, false)}
        </p>
      </div>
      <button
        :if={@warning.closable}
        id="enterprise-warning-close"
        type="button"
        phx-click="close_enterprise_warning"
        aria-label="Close the warning"
        class="btn btn-ghost btn-sm shrink-0"
      >
        <.icon name="hero-x-mark" class="size-4" />
      </button>
    </section>
    """
  end

  defp labels([%{label: label}]), do: EnterpriseRequired.in_sentence(label)

  defp labels(features) do
    {last, first} =
      features |> Enum.map(&EnterpriseRequired.in_sentence(&1.label)) |> List.pop_at(-1)

    "#{Enum.join(first, ", ")} and #{last}"
  end

  defp add([_one]), do: "adds"
  defp add(_several), do: "add"

  defp day(date), do: Calendar.strftime(date, "%-d %B %Y")
end
