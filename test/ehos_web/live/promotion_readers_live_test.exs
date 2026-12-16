defmodule EhosWeb.PromotionReadersLiveTest do
  # D-132 in the console, through Ehos.Promotions as the API goes (P-4): a promotion refused for a
  # reader it breaks offers a break on purpose with a reason, and its review says what it breaks
  # and what the check of the readers could not settle.
  use EhosWeb.ConnCase, async: true

  import Ehos.PromotionReadersFixtures
  import Hammox
  import Phoenix.LiveViewTest

  alias Ehos.Deployments.Promotion
  alias Ehos.Repo

  @moduletag evidence: "FM-27"
  @moduletag :capture_log

  setup :verify_on_exit!

  setup do
    c = two_applications()
    in_production(c, c.sales, graph(c.sales, [v(c.sales, "placed.v1")]))

    in_production(
      c,
      c.office,
      graph(c.office, [], [v(c.sales, "placed.v1"), v(c.sales, "invoiced.v1")])
    )

    Map.put(c, :v2, candidate(c, c.sales, graph(c.sales, [v(c.sales, "placed.v2")])))
  end

  defp promotions(c, scope) do
    {:ok, view, _html} =
      build_conn()
      |> log_in_person(scope.person)
      |> live(~p"/applications/#{c.sales.name}/promotions")

    view
  end

  test "a break with no reason is said under the reason, and the break's form stays", c do
    view = promotions(c, c.developer)

    view
    |> element("#promote-#{c.v2.id}-#{c.production.name}")
    |> render_click()

    view |> form("#break-form", breaking: %{reason: ""}) |> render_submit()

    assert has_element?(view, "#breaking_reason-errors", "1 to 1024 characters")
    assert has_element?(view, "#break-readers", c.office.name)
    refute has_element?(view, "#flash-error")
    refute Repo.get_by(Promotion, candidate_id: c.v2.id)
  end

  test "a break whose reason is not text is refused as one without a reason", c do
    view = promotions(c, c.developer)
    view |> element("#promote-#{c.v2.id}-#{c.production.name}") |> render_click()

    render_submit(view, "request", %{
      "candidate" => c.v2.id,
      "environment" => c.production.name,
      "breaking" => %{"reason" => %{"x" => 1}}
    })

    assert has_element?(view, "#breaking_reason-errors", "1 to 1024 characters")
    refute Repo.get_by(Promotion, candidate_id: c.v2.id)
  end

  test "a break sent as something other than text is refused, not a crash", c do
    view = promotions(c, c.developer)

    render_hook(view, "request", %{
      "candidate" => c.v2.id,
      "environment" => c.production.name,
      "break" => %{"x" => 1}
    })

    assert has_element?(view, "#flash-error", "1 to 1024 characters")
    refute Repo.get_by(Promotion, candidate_id: c.v2.id)
  end

  test "a refused request offers a break on purpose, which waits with its reason", c do
    view = promotions(c, c.developer)

    view
    |> element("#promote-#{c.v2.id}-#{c.production.name}")
    |> render_click()

    assert has_element?(view, "#break-readers", v(c.sales, "placed.v1"))
    assert has_element?(view, "#break-readers", c.office.name)

    view
    |> form("#break-form", breaking: %{reason: "office moves next week"})
    |> render_submit()

    assert %Promotion{break_reason: "office moves next week"} =
             promotion = Repo.get_by!(Promotion, candidate_id: c.v2.id)

    {:ok, review, _html} =
      build_conn()
      |> log_in_person(c.owner.person)
      |> live(~p"/applications/#{c.sales.name}/promotions/#{promotion.id}")

    assert has_element?(review, "#breaks-readers", "office moves next week")
    assert has_element?(review, "#breaks-readers", "Only a person who can approve")
    assert has_element?(review, "#readers-said", v(c.sales, "invoiced.v1"))
    refute has_element?(review, "#approve")
  end
end
