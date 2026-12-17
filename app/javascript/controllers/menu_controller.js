import { Controller } from "@hotwired/stimulus"

// Closes a <details> dropdown (the nav's account menu) when you click
// outside it or press Escape; <details> handles opening by itself. It's
// also shut before Turbo caches the page: live refreshes leave a <details>
// as it is (application.js), so a menu left open in the cached copy would
// stay open on the next visit to that page.
export default class extends Controller {
  connect() {
    this.shut = () => { this.element.open = false }
    document.addEventListener("turbo:before-cache", this.shut)
  }

  disconnect() {
    document.removeEventListener("turbo:before-cache", this.shut)
  }

  outside(event) {
    if (this.element.open && !this.element.contains(event.target)) this.element.open = false
  }

  close() {
    if (!this.element.open) return
    this.element.open = false
    this.element.querySelector("summary")?.focus()
  }
}
