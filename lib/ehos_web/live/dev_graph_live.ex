defmodule EhosWeb.DevGraphLive do
  @moduledoc """
  A page that exists in development only, at `/dev/graph`: eh_os_contract_graph's canvas drawing
  the package's own example documents, one domain's system and two domains joined into a
  landscape, under the console's content security policy (D-123).

  It is there to see the canvas inside the console, with the console's styles and policy, before
  any page a person reaches draws with it. Its documents are read from the dependency's test
  fixtures, which only a development checkout has.
  """

  use EhosWeb, :live_view

  alias EhOsContract.GraphRenderer.Landscape

  # Read where the dependency is checked out, when this module compiles: the fixtures are not part
  # of the package's application, so no release carries them.
  @fixtures Path.join(Mix.Project.deps_paths()[:eh_os_contract_graph] || "", "test/fixtures")

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_scope={@current_scope}>
      <.header>
        The graph canvas
        <:subtitle>
          The example documents of eh_os_contract_graph. This page exists in development only.
        </:subtitle>
      </.header>

      <section id="dev-graph-domain" class="space-y-2">
        <h2 class="text-sm font-semibold text-fg-secondary">One domain: {@domain["name"]}</h2>
        <.live_component
          module={EhOsContract.GraphRenderer.Canvas}
          id="dev-graph-domain-canvas"
          document={@domain}
          view={:system}
        />
      </section>

      <section id="dev-graph-landscape" class="mt-8 space-y-2">
        <h2 class="text-sm font-semibold text-fg-secondary">Two domains joined</h2>
        <.live_component
          module={EhOsContract.GraphRenderer.Canvas}
          id="dev-graph-landscape-canvas"
          document={@landscape}
          view={:landscape}
        />
      </section>
    </Layouts.app>
    """
  end

  @impl true
  def mount(_params, _session, socket) do
    billing = fixture("domain.billing.json")
    ledger = fixture("domain.ledger.json")

    {:ok,
     socket
     # Set by the live session's mount, or nobody when the page is mounted alone, as in its test.
     |> assign_new(:current_scope, fn -> nil end)
     |> assign(:page_title, "Graph canvas")
     |> assign(:domain, billing)
     |> assign(:landscape, Landscape.join([{"billing", billing}, {"ledger", ledger}]))}
  end

  # The two names are the constants above, inside the dependency's fixtures, and the page exists
  # in development only: no reader's input reaches the path.
  # sobelow_skip ["Traversal.FileModule"]
  defp fixture(name), do: @fixtures |> Path.join(name) |> File.read!() |> Jason.decode!()
end
