defmodule EhosWeb.PageHTML do
  @moduledoc """
  Renders the pages of `EhosWeb.PageController`, from the templates in the `page_html` directory.
  """
  use EhosWeb, :html

  alias EhosWeb.ApplicationFacts

  embed_templates "page_html/*"

  @doc "The console's home page, with the links the signed-in person may follow."
  @spec home(map()) :: Phoenix.LiveView.Rendered.t()
  def home(assigns)

  @doc "Sends someone who may not open the console on to their application's `address`."
  @spec continue(map()) :: Phoenix.LiveView.Rendered.t()
  def continue(assigns)

  @doc """
  The page for someone who may not open the console: their `applications`, or that they have none.
  """
  @spec no_console(map()) :: Phoenix.LiveView.Rendered.t()
  def no_console(assigns)
end
