import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"

// Keeps a long-open board current. Live updates arrive over Action Cable;
// this also refreshes when the tab comes back into view (catching anything
// missed while the device slept) and, on the wall, every `interval` seconds
// as a safety net if the websocket quietly drops. The page is never older
// than `interval`, but a live refresh counts: the wait starts again from the
// last time the page was rendered, so a busy board isn't asked for twice.
const JUST_NOW = 5 * 1000 // flicking between tabs isn't worth a refresh

export default class extends Controller {
  static values = { interval: Number }

  connect() {
    this.onVisible = () => {
      if (document.visibilityState === "visible" && Date.now() - this.renderedAt > JUST_NOW) this.refresh()
    }
    this.onRender = () => this.wait()
    document.addEventListener("visibilitychange", this.onVisible)
    document.addEventListener("turbo:render", this.onRender)
    this.wait()
  }

  disconnect() {
    document.removeEventListener("visibilitychange", this.onVisible)
    document.removeEventListener("turbo:render", this.onRender)
    clearInterval(this.timer)
  }

  wait() {
    this.renderedAt = Date.now()
    clearInterval(this.timer)
    if (this.intervalValue <= 0) return
    this.timer = setInterval(() => {
      if (document.visibilityState === "visible") this.refresh()
    }, this.intervalValue * 1000)
  }

  refresh() {
    Turbo.visit(window.location.href, { action: "replace" })
  }
}
