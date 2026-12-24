defmodule EhosWeb.Passkeys do
  @moduledoc """
  What the console's pages share for a passkey (D-257): the console as a relying party, the button
  and the hidden fields that carry a passkey's answer to `EhosWeb.PersonSessionController`,
  reading them back, and what a page says when the browser makes or uses no passkey. The
  browser's side is the hook `Passkey`, in `assets/js/passkey.js`.
  """

  use Phoenix.Component

  @fields ~w(id authenticator_data client_data_json signature user_handle)

  @doc """
  The console as a relying party: its host, its origin as a browser sends it, and the name of the
  installation, which an authenticator shows beside the passkey. A passkey works only at this
  host, so a change of the console's address ends every passkey.
  """
  @spec relying_party() :: %{id: String.t(), origin: String.t(), name: String.t()}
  def relying_party,
    do: %{
      id: EhosWeb.Endpoint.host(),
      origin: EhosWeb.Endpoint.url(),
      name: Ehos.Installation.display_name()
    }

  @doc """
  The second factor that a form posted: `{:passkey, relying_party, answer}` when its hidden fields
  hold a passkey's answer, or else its code, which may be `nil`.
  """
  @spec second_factor(term()) :: {:passkey, map(), map()} | term()
  def second_factor(%{"passkey" => %{"id" => id} = answer}) when is_binary(id) and id != "",
    do: {:passkey, relying_party(), Map.take(answer, @fields)}

  def second_factor(%{} = params), do: params["code"]
  def second_factor(_params), do: nil

  @doc """
  What a page says when the browser made or used no passkey, by the name of the browser's error:
  the person cancelled or waited too long, or the device holds no passkey for this console.
  """
  @spec failed(term()) :: String.t()
  def failed("NotAllowedError"),
    do:
      "EHOS got no passkey. You cancelled, the time ended, or this device has no passkey for " <>
        "this console. Try again, or use another way to sign in."

  def failed("InvalidStateError"),
    do: "This device has a passkey for your account already. Each device needs only one."

  def failed(_other),
    do: "Your browser did not make or use a passkey. Try again, or use another browser."

  @doc """
  The hidden fields that carry a passkey's answer, which the hook fills, and the button that starts
  it, inside a form. `action` is where the form then posts, when not to its own action. A browser
  without passkeys hides the button.
  """
  attr :id, :string, required: true
  attr :action, :string, default: nil
  attr :class, :any, default: "btn btn-secondary w-full"
  slot :inner_block, required: true

  @spec passkey_button(map()) :: Phoenix.LiveView.Rendered.t()
  def passkey_button(assigns) do
    assigns = assign(assigns, :fields, @fields)

    ~H"""
    <div id={"#{@id}-fields"} phx-update="ignore">
      <input
        :for={field <- @fields}
        type="hidden"
        name={"person[passkey][#{field}]"}
        id={"#{@id}-#{field}"}
        value=""
      />
    </div>
    <button
      type="button"
      id={@id}
      phx-hook="Passkey"
      data-passkey="sign-in"
      data-passkey-action={@action}
      class={@class}
    >
      {render_slot(@inner_block)}
    </button>
    """
  end
end
