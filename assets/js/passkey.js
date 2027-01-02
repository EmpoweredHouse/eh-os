// D-257: the browser's side of a passkey, over the browser's own WebAuthn functions. The server
// gives the options and checks every answer; this hook only carries them.
//
// - On a form with data-passkey="register", a submit asks the LiveView for the options of a new
//   passkey ("passkey_options", with the form's fields), makes the passkey, and sends what the
//   browser answers ("add_passkey"). A refusal of the browser or of the person goes back as
//   "passkey_failed", with its name.
// - On a button with data-passkey="sign-in", on a page before a sign-in, which has no live
//   connection (D-261), a click asks the server for the options of a sign-in, at
//   data-passkey-options, for what data-passkey-for says and with the link's token or the attempt
//   in the form, if any. It uses a passkey, writes the answer into the fields person[passkey][…]
//   of the button's form, and submits the form. Fields marked data-passkey-optional, such as the
//   code, are not required then. When the browser used no passkey, it shows the element of the
//   form whose data-passkey-failed names the browser's error, or "Error" for any other. When the
//   server has no options for the form's attempt, as the time to answer ended or another sign-in
//   started, it submits the form with no answer, and the server says why it refuses. When it gives
//   none otherwise, it opens the page again, which says what to do now. A button with
//   data-passkey-remember-me writes that value into the form's field person[remember_me] before it
//   submits, so a form with two such buttons asks, as the password does, whether to stay signed in.
//   While one button of a form waits for the browser, the form's other buttons do nothing.
//
// A browser without WebAuthn hides the control: data-passkey-unsupported names the element to show
// instead, if any.

const encode = buffer => btoa(String.fromCharCode(...new Uint8Array(buffer)))
  .replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "")

const decode = text => {
  const base64 = text.replace(/-/g, "+").replace(/_/g, "/")
  const binary = atob(base64 + "=".repeat((4 - base64.length % 4) % 4))
  return Uint8Array.from(binary, c => c.charCodeAt(0))
}

const descriptors = list => (list || []).map(c => ({...c, id: decode(c.id)}))

const creationOptions = options => ({
  ...options,
  challenge: decode(options.challenge),
  user: {...options.user, id: decode(options.user.id)},
  excludeCredentials: descriptors(options.excludeCredentials),
})

const requestOptions = options => ({
  ...options,
  challenge: decode(options.challenge),
  allowCredentials: descriptors(options.allowCredentials),
})

const supported = () =>
  typeof window.PublicKeyCredential === "function" && !!navigator.credentials

// The form's fields by their own names: "passkey[name]" is sent as "name".
const fields = form => Object.fromEntries(
  [...new FormData(form)]
    .filter(([key, value]) => typeof value === "string" && !key.startsWith("_"))
    .map(([key, value]) => [key.replace(/^[^[]+\[([^\]]+)\]$/, "$1"), value])
)

const register = hook => {
  hook.el.addEventListener("submit", event => {
    event.preventDefault()
    if (hook.busy) return
    hook.busy = true

    // A push that cannot reach the server rejects, and the next submit may try again.
    hook.pushEvent("passkey_options", fields(hook.el)).catch(() => null).then(reply => {
      if (!reply || !reply.options) { hook.busy = false; return }

      navigator.credentials.create({publicKey: creationOptions(reply.options)})
        .then(credential => hook.pushEvent("add_passkey", {
          ...fields(hook.el),
          attestation_object: encode(credential.response.attestationObject),
          client_data_json: encode(credential.response.clientDataJSON),
          transports: credential.response.getTransports ? credential.response.getTransports() : [],
        }))
        .catch(error => hook.pushEvent("passkey_failed", {name: error.name || "Error"}))
        .finally(() => { hook.busy = false })
    })
  })
}

const held = (form, name) => form.querySelector(`input[name="person[${name}]"]`)?.value || ""

// The server's answer about the options for the button's form.
const askOptions = (button, form) => {
  return fetch(button.dataset.passkeyOptions, {
    method: "POST",
    headers: {"x-csrf-token": document.querySelector("meta[name='csrf-token']").content},
    body: new URLSearchParams({
      for: button.dataset.passkeyFor, token: held(form, "token"), attempt: held(form, "attempt"),
    }),
  })
}

const showFailure = (form, name) => {
  const messages = [...form.querySelectorAll("[data-passkey-failed]")]
  const shown = messages.find(message => message.dataset.passkeyFailed === name) ||
    messages.find(message => message.dataset.passkeyFailed === "Error")
  messages.forEach(message => { message.hidden = message !== shown })
}

const signIn = button => {
  const form = button.form

  button.addEventListener("click", async event => {
    event.preventDefault()
    if (!form || form.dataset.passkeyBusy) return

    const optional = [...form.querySelectorAll("[data-passkey-optional]")]
    const required = optional.map(input => input.required)
    const restore = () => optional.forEach((input, index) => { input.required = required[index] })
    optional.forEach(input => { input.required = false })
    if (!form.reportValidity()) { restore(); return }

    form.dataset.passkeyBusy = "true"
    try {
      const response = await askOptions(button, form)
      if (response.status === 404 && held(form, "attempt")) { form.submit(); return }
      // Opened by its address and not reloaded, which would post again a form that brought it.
      if (!response.ok) { window.location.replace(window.location.href); return }
      const reply = await response.json()

      const credential = await navigator.credentials.get({publicKey: requestOptions(reply.options)})
      const {authenticatorData, clientDataJSON, signature, userHandle} = credential.response
      const answer = {
        id: credential.id,
        authenticator_data: encode(authenticatorData),
        client_data_json: encode(clientDataJSON),
        signature: encode(signature),
        user_handle: userHandle ? encode(userHandle) : "",
        token: reply.token,
      }
      for (const [key, value] of Object.entries(answer)) {
        const input = form.querySelector(`input[name="person[passkey][${key}]"]`)
        if (input) input.value = value
      }
      const remember = form.querySelector('input[name="person[remember_me]"]')
      if (remember && button.dataset.passkeyRememberMe) remember.value = button.dataset.passkeyRememberMe
      form.submit()
    } catch (error) {
      delete form.dataset.passkeyBusy
      restore()
      showFailure(form, error.name)
    }
  })
}

export const Passkey = {
  mounted() {
    if (!supported()) {
      this.el.hidden = true
      const instead = this.el.dataset.passkeyUnsupported
      if (instead) document.getElementById(instead)?.removeAttribute("hidden")
      return
    }
    if (this.el.dataset.passkey === "register") register(this)
    else signIn(this.el)
  },
}
