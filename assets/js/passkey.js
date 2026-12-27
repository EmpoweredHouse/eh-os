// D-257: the browser's side of a passkey, over the browser's own WebAuthn functions. The server
// gives the options through the LiveView and checks every answer; this hook only carries them.
//
// - On a form with data-passkey="register", a submit asks the LiveView for the options of a new
//   passkey ("passkey_options", with the form's fields), makes the passkey, and sends what the
//   browser answers ("add_passkey"). A refusal of the browser or of the person goes back as
//   "passkey_failed", with its name.
// - On a button with data-passkey="sign-in", a click asks the LiveView for the options of a
//   sign-in ("passkey_options"), uses a passkey, writes the answer into the fields
//   person[passkey][…] of the button's form, and submits the form to its action, or to the
//   button's data-passkey-action. Fields marked data-passkey-optional, such as the code, are not
//   required then, and fields marked data-passkey-only, disabled until then, are sent.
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

const signIn = hook => {
  const form = hook.el.form
  hook.el.addEventListener("click", event => {
    event.preventDefault()
    if (hook.busy || !form) return

    const optional = [...form.querySelectorAll("[data-passkey-optional]")]
    optional.forEach(input => { input.dataset.passkeyRequired = input.required; input.required = false })
    if (!form.reportValidity()) {
      optional.forEach(input => { input.required = input.dataset.passkeyRequired === "true" })
      return
    }
    hook.busy = true

    const restore = () =>
      optional.forEach(input => { input.required = input.dataset.passkeyRequired === "true" })

    hook.pushEvent("passkey_options", {}).catch(() => null).then(reply => {
      if (!reply || !reply.options) { hook.busy = false; restore(); return }

      navigator.credentials.get({publicKey: requestOptions(reply.options)})
        .then(credential => {
          const answer = {
            id: credential.id,
            authenticator_data: encode(credential.response.authenticatorData),
            client_data_json: encode(credential.response.clientDataJSON),
            signature: encode(credential.response.signature),
            user_handle: credential.response.userHandle ? encode(credential.response.userHandle) : "",
          }
          for (const [key, value] of Object.entries({...answer, token: reply.token || ""})) {
            const input = form.querySelector(`input[name="person[passkey][${key}]"]`)
            if (input) input.value = value
          }
          form.querySelectorAll("[data-passkey-only]").forEach(input => { input.disabled = false })
          if (hook.el.dataset.passkeyAction) form.action = hook.el.dataset.passkeyAction
          form.submit()
        })
        .catch(error => {
          hook.busy = false
          restore()
          hook.pushEvent("passkey_failed", {name: error.name || "Error"})
        })
    })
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
    else signIn(this)
  },
}
