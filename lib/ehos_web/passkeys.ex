defmodule EhosWeb.Passkeys do
  @moduledoc """
  What the console's pages share for a passkey (D-257): the console as a relying party, the button
  and the hidden fields that carry a passkey's answer to `EhosWeb.PersonSessionController`,
  reading them back, and what a page says when the browser makes or uses no passkey. The
  browser's side is the hook `Passkey`, in `assets/js/passkey.js`.
  """

  use Phoenix.Component
  use EhosWeb, :verified_routes

  @fields ~w(id authenticator_data client_data_json signature user_handle)
  @salt "passkey challenge"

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
  What the browser's hook asks for before it uses a passkey: a new challenge's options for `person`, or
  for any passkey with `nil`, and the challenge signed for `purpose`, which the form posts back
  with the answer. EHOS keeps nothing until a passkey answers, so a page anyone opens writes
  nothing. `:sign_in` is the log-in page's passkey alone; `:second_factor` is a passkey after a
  first factor. A challenge given for one is not accepted for the other.
  """
  @spec options(Ehos.Accounts.Person.t() | nil, :sign_in | :second_factor) :: map()
  def options(person, purpose) do
    {bytes, options} = Ehos.Accounts.passkey_options(person, relying_party())
    %{options: options, token: Phoenix.Token.sign(EhosWeb.Endpoint, @salt, {purpose, bytes})}
  end

  @doc """
  The second factor that a form posted: `{:passkey, relying_party, answer}` when its hidden fields
  hold a passkey's answer, or else its code, which may be `nil`. The answer carries its challenge
  as `:challenge` only when the form posted one that `options/2` signed for `:second_factor` in
  its time; `Ehos.Accounts` refuses an answer without one.
  """
  @spec second_factor(term()) :: {:passkey, map(), map()} | term()
  def second_factor(%{"passkey" => %{"id" => id}} = params) when is_binary(id) and id != "",
    do: {:passkey, relying_party(), answer(params, :second_factor)}

  def second_factor(%{} = params), do: params["code"]
  def second_factor(_params), do: nil

  @doc """
  The passkey's answer that a form posted, with its challenge as `:challenge` when `options/2`
  signed it for `purpose` in its time, as `second_factor/1` reads it.
  """
  @spec answer(term(), :sign_in | :second_factor) :: map()
  def answer(%{"passkey" => %{} = answer}, purpose) do
    answer
    |> Map.take(@fields)
    |> with_challenge(challenge(answer["token"], purpose))
  end

  def answer(_params, _purpose), do: %{}

  defp challenge(token, purpose) when is_binary(token) do
    max_age = Ehos.Accounts.passkey_challenge_seconds()

    case Phoenix.Token.verify(EhosWeb.Endpoint, @salt, token, max_age: max_age) do
      {:ok, {^purpose, bytes}} when is_binary(bytes) -> bytes
      _other -> nil
    end
  end

  defp challenge(_token, _purpose), do: nil

  defp with_challenge(answer, nil), do: answer
  defp with_challenge(answer, bytes), do: Map.put(answer, :challenge, bytes)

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
  it, inside a form that posts. `for` says what the passkey stands for: a sign-in alone, or the
  second factor. The browser asks `EhosWeb.PasskeyController` for the challenge. Why it used no
  passkey is on the page, hidden until the hook shows it. A browser without passkeys hides the
  button.

  With `once`, the form asks as the password does whether the person stays signed in: the button of
  `inner_block` keeps the person signed in, a second button signs in only for this browser
  session, and the hook writes the clicked button's answer into the hidden field
  `person[remember_me]`. The `label` of `once` gives a screen reader the second button's whole
  action, where its visible words are as short as the password's.
  """
  attr :id, :string, required: true
  attr :for, :atom, required: true, values: [:sign_in, :second_factor]
  attr :class, :any, default: "btn btn-secondary w-full"
  slot :inner_block, required: true

  slot :once do
    attr :label, :string, doc: "the button's whole action, for a screen reader"
  end

  @spec passkey_button(map()) :: Phoenix.LiveView.Rendered.t()
  def passkey_button(assigns) do
    assigns = assign(assigns, :fields, @fields ++ ["token"])

    ~H"""
    <input
      :for={field <- @fields}
      type="hidden"
      name={"person[passkey][#{field}]"}
      id={"#{@id}-#{field}"}
      value=""
    />
    <input
      :if={@once != []}
      type="hidden"
      name="person[remember_me]"
      id={"#{@id}-remember-me"}
      value="false"
    />
    <button
      type="button"
      id={@id}
      phx-hook="Passkey"
      data-passkey="sign-in"
      data-passkey-for={@for}
      data-passkey-options={~p"/people/passkey-options"}
      data-passkey-remember-me={@once != [] && "true"}
      class={@class}
    >
      {render_slot(@inner_block)}
    </button>
    <button
      :if={@once != []}
      type="button"
      id={"#{@id}-once"}
      phx-hook="Passkey"
      data-passkey="sign-in"
      data-passkey-for={@for}
      data-passkey-options={~p"/people/passkey-options"}
      data-passkey-remember-me="false"
      aria-label={@once |> List.first() |> Map.get(:label)}
      class="btn btn-secondary w-full mt-2"
    >
      {render_slot(@once)}
    </button>
    <p
      :for={name <- ["NotAllowedError", "Error"]}
      id={"#{@id}-failed-#{name}"}
      data-passkey-failed={name}
      role="alert"
      hidden
      class="mt-2 text-sm text-error-ink"
    >
      {failed(name)}
    </p>
    """
  end
end
