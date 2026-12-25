// D-261: a form that posts and has data-submit-once is sent one time. A link that EHOS mailed works
// once, so a second click would answer that the link is refused, although the first one signed the
// person in. The buttons are disabled after the browser has read the form, as a disabled button's
// own name and value are not sent. A page the browser takes back from its cache is loaded again by
// LiveView, so its forms work.
export const submitOnce = () => {
  document.addEventListener("submit", event => {
    const form = event.target
    if (!(form instanceof HTMLFormElement) || !form.hasAttribute("data-submit-once")) return
    if (form.dataset.submitted) { event.preventDefault(); return }

    form.dataset.submitted = "true"
    setTimeout(() => form.querySelectorAll("button").forEach(button => { button.disabled = true }))
  })
}
