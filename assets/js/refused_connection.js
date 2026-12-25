// D-261: the server refuses the live connection of a browser that is not signed in. An open page meets
// that when its session ended while it was not connected, as on a computer that slept: LiveView
// would then try for ever. The page is loaded again instead, which leads to the log-in page.
//
// The server also refuses a page of another address than its own with 403, where a reload does not
// help, so one tab reloads at most twice in a row, until a connection opens. A refused WebSocket
// has no status in the browser; the long-poll that LiveView falls back to says 403.
const KEY = "ehos:refused-connection-reloads"
const MAX_RELOADS = 2

export const reloadWhenRefused = socket => {
  socket.onOpen(() => sessionStorage.removeItem(KEY))
  socket.onError(error => {
    if (error !== 403) return

    const reloads = Number(sessionStorage.getItem(KEY)) || 0
    if (reloads >= MAX_RELOADS) return

    sessionStorage.setItem(KEY, String(reloads + 1))
    window.location.reload()
  })
}
