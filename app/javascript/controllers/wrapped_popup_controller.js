import { Controller } from "@hotwired/stimulus"

// "There's a package at the door" on the home page (wrapped/_invitation).
// Opens by itself until it's closed, which is saved, and leaves the banner
// behind it. Following "Open it" doesn't close it, so it counts only once
// someone has really turned it down.
export default class extends Controller {
  static values = { url: String }

  connect() {
    // A live refresh would morph it shut (the server's copy isn't open).
    this.keep = (event) => { if (event.target === this.element && this.element.open) event.preventDefault() }
    this.element.addEventListener("turbo:before-morph-element", this.keep)
    if (!this.element.open) this.element.showModal()
  }

  disconnect() {
    this.element.removeEventListener("turbo:before-morph-element", this.keep)
  }

  closed() {
    fetch(this.urlValue, {
      method: "POST",
      credentials: "same-origin",
      headers: { "X-CSRF-Token": document.querySelector("meta[name='csrf-token']")?.content || "" }
    }).then(() => this.element.remove(), (error) => console.warn("Couldn't save that you closed Wrapped", error))
  }
}
