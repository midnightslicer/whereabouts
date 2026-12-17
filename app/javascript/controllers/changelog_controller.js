import { Controller } from "@hotwired/stimulus"

// "What's new" (layouts/_changelog). Opens by itself when there's an update
// you haven't seen (auto). The version on the account page opens it with an
// invoker command (commandfor="changelog" command="show-modal"); where the
// browser doesn't run those yet, a click on anything with
// data-changelog-open opens it here instead. Closing it any way at all (Got
// it, Escape, a tap outside) counts as seen: it posts once and stops opening
// by itself. Tap-outside is closedby="any", or application.js's stand-in.
export default class extends Controller {
  static values = { auto: Boolean, url: String }

  connect() {
    // A live refresh morphs the page to the server's copy, where the dialog
    // isn't open: leave it alone while it is.
    this.keep = (event) => { if (event.target === this.element && this.element.open) event.preventDefault() }
    this.element.addEventListener("turbo:before-morph-element", this.keep)
    if (!("commandForElement" in HTMLButtonElement.prototype)) {
      this.openFrom = this.openFrom.bind(this)
      window.addEventListener("click", this.openFrom)
    }
    if (this.autoValue && !this.element.open) this.element.showModal()
  }

  disconnect() {
    this.element.removeEventListener("turbo:before-morph-element", this.keep)
    window.removeEventListener("click", this.openFrom)
  }

  openFrom(event) {
    if (!event.target.closest?.("[data-changelog-open]")) return
    event.preventDefault()
    if (!this.element.open) this.element.showModal()
  }

  closed() {
    if (!this.autoValue) return
    this.autoValue = false
    fetch(this.urlValue, {
      method: "POST",
      credentials: "same-origin",
      headers: { "X-CSRF-Token": document.querySelector("meta[name='csrf-token']")?.content || "" }
    }).catch((error) => console.warn("Couldn't save that you've seen what's new", error))
  }
}
