defmodule EhosWeb.ApplicationFacts do
  @moduledoc """
  The three facts of an application in a list of applications (`Ehos.Deployments.facts/2`), as
  Home's "Your applications" and the Applications page show them: what runs in its production
  environments, its open previews and when it was last deployed. Each writes `—` when the reader
  may read none of the application's deployments, and the first two when the reader may read no
  environment of that kind.
  """

  use Phoenix.Component

  use Phoenix.VerifiedRoutes,
    endpoint: EhosWeb.Endpoint,
    router: EhosWeb.Router,
    statics: EhosWeb.static_paths()

  import EhosWeb.CoreComponents, only: [time_ago: 1]

  alias EhosWeb.ApplicationLive.Format

  attr :application, :string, required: true, doc: "the application's name"
  attr :facts, :map, required: true, doc: "its facts, or nil"
  attr :link?, :boolean, default: true, doc: "whether the reader may open the application's page"

  @doc """
  The image in force in each production environment, after the environment's name, or that
  nothing runs there. Each image links to the environment's page, which says where it came from.
  """
  @spec production(map()) :: Phoenix.LiveView.Rendered.t()
  def production(%{facts: %{in_production: [_ | _] = listed}} = assigns) do
    assigns = assign(assigns, :listed, listed)

    ~H"""
    <span
      :for={running <- @listed}
      class="block whitespace-nowrap font-mono text-[12.5px]"
    >
      {running.environment}
      <.link
        :if={@link?}
        navigate={~p"/applications/#{@application}/environments/#{running.environment}"}
        title={running.image}
        class="underline"
      >
        {Format.short_image(running.image)}
      </.link>
      <span :if={!@link?} title={running.image}>{Format.short_image(running.image)}</span>
    </span>
    """
  end

  def production(%{facts: %{in_production: []}} = assigns), do: ~H"Nothing deployed"
  def production(assigns), do: ~H"—"

  attr :facts, :map, required: true, doc: "the application's facts, or nil"

  @doc "The number of its open previews."
  @spec previews(map()) :: Phoenix.LiveView.Rendered.t()
  def previews(%{facts: %{previews: count}} = assigns) when is_integer(count),
    do: ~H"{@facts.previews}"

  def previews(assigns), do: ~H"—"

  attr :facts, :map, required: true, doc: "the application's facts, or nil"

  @doc "How long ago it was last deployed, or that it never was."
  @spec last_deployed(map()) :: Phoenix.LiveView.Rendered.t()
  def last_deployed(%{facts: %{last_deployed_at: %DateTime{}}} = assigns),
    do: ~H"<.time_ago at={@facts.last_deployed_at} />"

  def last_deployed(%{facts: %{last_deployed_at: nil}} = assigns), do: ~H"Never"
  def last_deployed(assigns), do: ~H"—"
end
