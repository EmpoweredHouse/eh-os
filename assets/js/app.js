// If you want to use Phoenix channels, run `mix help phx.gen.channel`
// to get started and then uncomment the line below.
// import "./user_socket.js"

// You can include dependencies in two ways.
//
// The simplest option is to put them in assets/vendor and
// import them using relative paths:
//
//     import "../vendor/some-package.js"
//
// Alternatively, you can `npm install some-package --prefix assets` and import
// them using a path starting with the package name:
//
//     import "some-package"
//
// If you have dependencies that try to import CSS, esbuild will generate a separate `app.css` file.
// To load it, simply add a second `<link>` to your `root.html.heex` file.

// Include phoenix_html to handle method=PUT/DELETE in forms and buttons.
import "phoenix_html"
// Establish Phoenix Socket and LiveView configuration.
import {Socket} from "phoenix"
import {LiveSocket} from "phoenix_live_view"
import {hooks as colocatedHooks} from "phoenix-colocated/ehos"
// D-86: the design system's components' hooks, such as the role picker's keyboard.
import {hooks as designHooks} from "phoenix-colocated/ehos_design"
import topbar from "../vendor/topbar"
// D-257: a passkey made and used through the browser's own WebAuthn functions.
import {Passkey} from "./passkey"
// D-261: the pages before a sign-in are plain forms, and only a signed-in person opens the socket.
import {reloadWhenRefused} from "./refused_connection"
import {submitOnce} from "./submit_once"

// D-123, #799: the graph canvas's hook, from ehos_contract_graph: its layout, pan, zoom and
// panels. Its code is imported on the first mount of a canvas, into a chunk of its own, so a page
// that draws nothing never fetches it. Each of LiveView's callbacks runs the hook's once that code
// is there, and the hook's other functions, which its callbacks call on `this`, are put on it then,
// never over what LiveView gives a hook. A chunk that cannot be fetched, as when a deployment
// replaced it meanwhile, is said in the browser's console, and the canvas stays as the server drew it.
const graphHook = () =>
  import("../../deps/ehos_contract_graph/packages/ehos_contract_graph/priv/static/ehos_contract_graph.esm.js")
    .then(module => module.EhosContractGraph)
    .catch(error => {
      console.error("The graph canvas's code could not be loaded; reload the page.", error)
      return {}
    })

const callbacks = ["mounted", "beforeUpdate", "updated", "destroyed", "disconnected", "reconnected"]

const EhosContractGraph = Object.fromEntries(callbacks.map(name => [name, function () {
  if (name === "mounted") {
    this._ehosGraph = graphHook().then(hook => {
      for (const [key, value] of Object.entries(hook)) {
        if (callbacks.includes(key)) continue
        if (key in this) console.error(`The graph canvas's hook would replace ${key}; it is left out.`)
        else this[key] = value
      }
      return hook
    })
  }
  this._ehosGraph?.then(hook => hook[name]?.call(this))
}]))

const csrfToken = document.querySelector("meta[name='csrf-token']").getAttribute("content")
const liveSocket = new LiveSocket("/live", Socket, {
  longPollFallbackMs: 2500,
  params: {_csrf_token: csrfToken},
  hooks: {...colocatedHooks, ...designHooks, EhosContractGraph, Passkey},
})

// Show progress bar on live navigation and form submits
topbar.config({barColors: {0: "#29d"}, shadowColor: "rgba(0, 0, 0, .3)"})
window.addEventListener("phx:page-loading-start", _info => topbar.show(300))
window.addEventListener("phx:page-loading-stop", _info => topbar.hide())

submitOnce()
reloadWhenRefused(liveSocket.getSocket())

// connect if there are any LiveViews on the page
liveSocket.connect()

// expose liveSocket on window for web console debug logs and latency simulation:
// >> liveSocket.enableDebug()
// >> liveSocket.enableLatencySim(1000)  // enabled for duration of browser session
// >> liveSocket.disableLatencySim()
window.liveSocket = liveSocket

// The lines below enable quality of life phoenix_live_reload
// development features:
//
//     1. stream server logs to the browser console
//     2. click on elements to jump to their definitions in your code editor
//
if (process.env.NODE_ENV === "development") {
  window.addEventListener("phx:live_reload:attached", ({detail: reloader}) => {
    // Enable server log streaming to client.
    // Disable with reloader.disableServerLogs()
    reloader.enableServerLogs()

    // Open configured PLUG_EDITOR at file:line of the clicked element's HEEx component
    //
    //   * click with "c" key pressed to open at caller location
    //   * click with "d" key pressed to open at function component definition location
    let keyDown
    window.addEventListener("keydown", e => keyDown = e.key)
    window.addEventListener("keyup", e => keyDown = null)
    window.addEventListener("click", e => {
      if(keyDown === "c"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtCaller(e.target)
      } else if(keyDown === "d"){
        e.preventDefault()
        e.stopImmediatePropagation()
        reloader.openEditorAtDef(e.target)
      }
    }, true)

    window.liveReloader = reloader
  })
}

