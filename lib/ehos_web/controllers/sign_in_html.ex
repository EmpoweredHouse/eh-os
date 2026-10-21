defmodule EhosWeb.SignInHTML do
  @moduledoc """
  The pages of sign-in that EHOS shows itself (D-64): a request it will not redirect, and a person
  it will not sign in. See the `sign_in_html` directory.
  """

  use EhosWeb, :html

  embed_templates "sign_in_html/*"

  # A person as another person reads them: their name and address, or the address alone.
  defp who(%{name: name, email: email}) when is_binary(name) and name != "",
    do: "#{name} (#{email})"

  defp who(%{email: email}), do: email
end
