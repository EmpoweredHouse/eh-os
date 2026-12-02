defmodule EhosWeb.SignInHTML do
  @moduledoc """
  Renders the pages of sign-in that EHOS shows itself (D-64): a request it will not redirect, a
  person it will not sign in, an assistant's consent (D-214), and a sign-out, from the templates in the `sign_in_html` directory.
  """

  use EhosWeb, :html

  embed_templates "sign_in_html/*"

  @doc "Asks the person to confirm an application's sign-out."
  @spec confirm_sign_out(map()) :: Phoenix.LiveView.Rendered.t()
  def confirm_sign_out(assigns)

  @doc "Asks the person what an assistant may do with their sign-in (D-214)."
  @spec consent(map()) :: Phoenix.LiveView.Rendered.t()
  def consent(assigns)

  @doc "Makes the authorization request again, at `authorize`, as a navigation of its own."
  @spec continue(map()) :: Phoenix.LiveView.Rendered.t()
  def continue(assigns)

  @doc "Says why EHOS does not sign the person in, or does not redirect the request."
  @spec refused(map()) :: Phoenix.LiveView.Rendered.t()
  def refused(assigns)

  @doc "Says the person signed out, and leaves for `return_to` when there is one."
  @spec signed_out(map()) :: Phoenix.LiveView.Rendered.t()
  def signed_out(assigns)
end
