// D-261: a form that posts and has data-submit-once is sent one time. A link that EHOS mailed works
// once, so a second click would answer that the link is refused, although the first one signed the
// person in. The buttons are disabled after the browser has read the form, as a disabled button's
// own name and value are not sent. They are enabled again when the page shows, as after the browser's
// Back: Firefox keeps a button disabled over a reload.
const setDisabled = (form, disabled) =>
  form.querySelectorAll("button").forEach(button => { button.disabled = disabled })

export const submitOnce = () => {
  document.addEventListener("submit", event => {
    const form = event.target
    if (!(form instanceof HTMLFormElement) || !form.hasAttribute("data-submit-once")) return
    if (form.dataset.submitted) { event.preventDefault(); return }

    form.dataset.submitted = "true"
    setTimeout(() => setDisabled(form, true))
  })
  window.addEventListener("pageshow", event => {
    document.querySelectorAll("form[data-submit-once]").forEach(form => {
      // The first show of a page can come after its form was sent, which stays sent.
      if (form.dataset.submitted && !event.persisted) return
      delete form.dataset.submitted
      setDisabled(form, false)
    })
  })
}
