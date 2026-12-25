defmodule EhosWeb.PlainPage do
  @moduledoc """
  Opens a page that a controller draws, looks at its elements, and posts its forms as a browser
  without JavaScript does: to the form's own action, with the fields the page holds. The pages
  before a sign-in are such pages (D-261), which `Phoenix.LiveViewTest` cannot open.
  """

  use Boundary, top_level?: true, check: [out: false]

  import ExUnit.Assertions
  import Phoenix.ConnTest

  @endpoint EhosWeb.Endpoint

  @enforce_keys [:conn, :html, :document]
  defstruct [:conn, :html, :document]

  @type t :: %__MODULE__{conn: Plug.Conn.t(), html: String.t(), document: LazyHTML.t()}

  @doc "Opens `path`, which must answer 200 and hold no live page."
  @spec open_page(Plug.Conn.t(), String.t()) :: t()
  def open_page(conn, path), do: conn |> get(path) |> page(200)

  @doc "The page that `conn` was answered with, under `status`."
  @spec page(Plug.Conn.t(), pos_integer()) :: t()
  def page(conn, status) do
    html = html_response(conn, status)
    page = %__MODULE__{conn: conn, html: html, document: LazyHTML.from_document(html)}
    refute on_page?(page, "[data-phx-session]")
    page
  end

  @doc "Whether an element matches `selector`."
  @spec on_page?(t(), String.t()) :: boolean()
  def on_page?(page, selector), do: Enum.any?(LazyHTML.query(page.document, selector))

  @doc "The text of the one element that matches `selector`."
  @spec page_text(t(), String.t()) :: String.t()
  def page_text(page, selector) do
    assert [_one] = Enum.to_list(LazyHTML.query(page.document, selector))
    page.document |> LazyHTML.query(selector) |> LazyHTML.text() |> String.replace(~r/\s+/, " ")
  end

  @doc """
  Posts the form that matches `selector` with `fields` typed over what it holds, by the names in
  it, such as `%{"person[email]" => "a@example.com"}`. A field the form does not have fails the
  test. `button:` is the selector of the button used, whose name, value and action count.
  """
  @spec submit(t(), String.t(), %{String.t() => String.t()}, keyword()) :: Plug.Conn.t()
  def submit(page, selector, fields \\ %{}, opts \\ []) do
    form = LazyHTML.query(page.document, selector)
    assert [action] = LazyHTML.attribute(form, "action")
    assert LazyHTML.attribute(form, "method") == ["post"]

    held = held(form)
    names = form |> LazyHTML.query("input[name]") |> LazyHTML.attribute("name")
    assert Map.keys(fields) -- names == []

    {pressed, action} = pressed(form, opts[:button], action)
    body = held |> Map.merge(fields) |> Map.merge(pressed) |> URI.encode_query()

    page.conn
    |> recycle()
    |> Plug.Conn.put_req_header("content-type", "application/x-www-form-urlencoded")
    |> post(action, body)
  end

  defp held(form) do
    for input <- LazyHTML.query(form, "input[name]:not([type=checkbox]), input[checked][name]"),
        into: %{},
        do: {attribute(input, "name"), attribute(input, "value") || ""}
  end

  defp pressed(_form, nil, action), do: {%{}, action}

  defp pressed(form, selector, action) do
    assert [button] = form |> LazyHTML.query(selector) |> Enum.to_list()
    name = attribute(button, "name")

    {if(name, do: %{name => attribute(button, "value") || ""}, else: %{}),
     attribute(button, "formaction") || action}
  end

  defp attribute(element, name), do: element |> LazyHTML.attribute(name) |> List.first()
end
