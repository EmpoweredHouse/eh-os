defmodule EhosWeb.ApplicationLive.Frame do
  @moduledoc """
  The frame of each tab of an application (D-223, D-230): its header, its one row of tabs, and
  under them what the application is and one sentence on what the tab shows, from the `@object` that
  `on_mount {EhosWeb.ObjectHooks, :application}` assigns. The page of one environment has the
  environment's name as its title, the path to it above, and a switcher to the others.
  """

  use EhosWeb, :html

  import EhosWeb.ApplicationLive.Environment, only: [environment_links: 1]

  alias EhosWeb.ApplicationLive.Format

  attr :object, :map, required: true, doc: "the `@object` of `EhosWeb.ObjectHooks`"
  attr :application, :map, required: true
  attr :active, :string, required: true, doc: "the id of the tab the page shows or is under"

  attr :builds?, :boolean,
    required: true,
    doc: "whether the Promotions tab is still the reader's, as the page read it again"

  attr :previews?, :boolean,
    required: true,
    doc: "whether the Previews tab is still the reader's, as the page read it again"

  attr :sentence, :string,
    default: nil,
    doc: "what the tab shows, after what the application is; none on the page of an environment"

  attr :environment, :map, default: nil, doc: "on the page of an environment, that environment"

  attr :environments, :list,
    default: [],
    doc: "on the page of an environment, those of the switcher"

  attr :logs?, :boolean, default: false, doc: "whether the reader may read the environment's logs"

  @doc """
  The header of an application's tab, the tabs the reader may open, and under them the sentence
  `#application-kind`. A tab whose right the page read again since it opened leaves with that right.

  ## Examples

      <.application_frame
        object={@object}
        application={@application}
        active="secrets"
        builds?={@builds? or @by_hand?}
        previews?={@previews?}
        sentence="This page shows the secrets in each environment, and their versions."
      />
  """
  @spec application_frame(map()) :: Phoenix.LiveView.Rendered.t()
  def application_frame(assigns) do
    assigns =
      assign(assigns,
        tabs: Enum.filter(assigns.object.tabs, &still_theirs?(&1.id, assigns))
      )

    ~H"""
    <.object_header
      title={if(@environment, do: @environment.name, else: @application.name)}
      path={header_path(@application, @environment)}
      switcher={if(@environment, do: switcher(@application, @environments, @environment))}
    >
      <:actions :if={@environment}>
        <.environment_links application={@application} environment={@environment} logs?={@logs?} />
      </:actions>
    </.object_header>
    <.object_tabs tabs={@tabs} active={@active} />
    <p id="application-kind" class="text-sm text-fg-secondary">
      <%= if @environment do %>
        {environment_kind(@environment, @application)}
      <% else %>
        {Format.kind(@application.kind)} · {@sentence}
        <.docs_link
          :if={@active in ["overview", "environments"]}
          path="architecture/operation/deployment-lifecycle.md"
        >
          A deployment and its lifecycle
        </.docs_link>
      <% end %>
    </p>
    """
  end

  defp still_theirs?("previews", assigns), do: assigns.previews?
  defp still_theirs?("promotions", assigns), do: assigns.builds?
  defp still_theirs?(_tab, _assigns), do: true

  # The path above the title: the list of applications, and, on the page of an environment, the
  # application and its tab Environments.
  defp header_path(_application, nil), do: [{"Applications", ~p"/applications"}]

  defp header_path(application, _environment) do
    [
      {"Applications", ~p"/applications"},
      {application.name, ~p"/applications/#{application.name}"},
      {"Environments", ~p"/applications/#{application.name}/environments"}
    ]
  end

  # The switcher of the page of an environment: the others the reader may see, production first.
  defp switcher(application, environments, environment) do
    item = fn environment ->
      %{
        id: environment.name,
        label: environment.name,
        to: ~p"/applications/#{application.name}/environments/#{environment.name}"
      }
    end

    %{
      sections:
        for(
          {kind, environments} <- environment_groups(environments),
          do: {section_label(kind), Enum.map(environments, item)}
        ),
      current: environment.name,
      all: {"All environments", ~p"/applications/#{application.name}/environments"}
    }
  end

  defp section_label(:production), do: "Production"
  defp section_label(:ephemeral), do: "Ephemeral environments"

  # The environments, production first and the ephemeral environments after it.
  defp environment_groups(environments) do
    for type <- [:production, :ephemeral],
        of_type = Enum.filter(environments, &(&1.type == type)),
        of_type != [],
        do: {type, of_type}
  end

  # What an environment is, under its name: production, or when an ephemeral one expires.
  defp environment_kind(%{type: :production}, application),
    do: "Production environment of #{application.name}"

  defp environment_kind(%{expires_at: %DateTime{} = at}, application),
    do:
      "Ephemeral environment of #{application.name}, expires " <>
        Calendar.strftime(at, "%Y-%m-%d %H:%M UTC")

  defp environment_kind(_ephemeral, application),
    do: "Ephemeral environment of #{application.name}"
end
