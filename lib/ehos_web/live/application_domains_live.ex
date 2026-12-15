defmodule EhosWeb.ApplicationDomainsLive do
  @moduledoc """
  The tab Domains of an application (D-155, D-230), at `/applications/:name/domains`: the domains
  of the company's own mapped to this application, each with its environment, its state, who added
  it and when, and a form that maps a domain to the application's public entry in one of its
  production environments. Each mapping links to its page (`EhosWeb.DomainLive`), which shows the
  DNS record to make.

  It needs `ehos.domain.manage` at the platform, as the installation's page of the domains of every
  application (`EhosWeb.DomainsLive`), whose card and form it shares
  (`EhosWeb.DomainsLive.Mappings`). `GET /api/v1/domains?application=<name>` lists the same.
  """

  use EhosWeb, :live_view
  use EhosWeb.Authorize, "ehos.domain.manage"

  on_mount {EhosWeb.ObjectHooks, :application}

  import EhosWeb.DomainsLive.Mappings, only: [mappings_card: 1]

  alias EhosWeb.DomainsLive
  alias EhosWeb.DomainsLive.Mappings

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope} navigation={@navigation}>
      <.object_header title={@application.name} path={[{"Applications", ~p"/applications"}]} />
      <.object_tabs tabs={@object.tabs} active="domains" />

      <.mappings_card
        title="Domains"
        application={@application.name}
        domains={@streams.domains}
        count={@count}
        form={@form}
        choices={@choices}
        allowed={@allowed}
        blocked={@blocked}
      >
        <:description>
          A domain of your company can show {@application.name} in a production environment in
          place of its own address. Your company makes one DNS record for each domain. Then EHOS
          gets a certificate for the domain from Let's Encrypt. Open a domain to see its DNS record
          and its state.
          <.docs_link path={DomainsLive.guide()}>Map a domain to an application</.docs_link>
        </:description>
      </.mappings_card>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    case Mappings.assign_mappings(socket, application: socket.assigns.application.name) do
      {:ok, socket} ->
        {:ok, socket}

      {:error, :forbidden} ->
        {:ok,
         socket
         |> put_flash(:error, DomainsLive.refusal(:forbidden))
         |> redirect(to: ~p"/applications/#{socket.assigns.application.name}")}
    end
  end

  @impl true
  def handle_event("draft", params, socket), do: {:noreply, Mappings.draft(params, socket)}
  def handle_event("map", params, socket), do: {:noreply, Mappings.map(params, socket)}
end
