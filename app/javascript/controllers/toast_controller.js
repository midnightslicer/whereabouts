import { Controller } from "@hotwired/stimulus"
import { currentSubscription, showLocalNotification } from "../lib/push"
import { announce } from "../lib/announce"

// A flash (flash_message) or an in-page notification (shared/_notification,
// appended to the #notifications stack by a broadcast while the app is
// open). Screen readers hear its text once, through lib/announce (the toasts
// themselves aren't live regions, so nothing is read twice). Notices and
// notifications go away by themselves after a while (not while hovered or
// focused); a toast with no delay (alerts) stays until "Dismiss". While a
// modal dialog is open the page behind it is inert, so the toast waits for
// it to close before it's read out or starts counting down.
// The system notification for the same update comes from the service worker,
// on a device that gets pushes. On one that can't (Brave on a computer), a
// tab in the background shows it itself when the server says it may buzz
// (`alert`); every open tab uses the same tag, so it shows once.
const KEEP = 4 // at most this many on screen; the oldest go first

export default class extends Controller {
  static values = { delay: { type: Number, default: 8000 }, alert: Boolean, title: String, body: String, path: String }

  connect() {
    // A live refresh morphs the page to the server's copy, which has no
    // toast in it; without this the morph removes a toast moments after it
    // appears (a move on the Where board, then everyone's refresh).
    this.keep = (event) => { if (event.target === this.element) event.preventDefault() }
    this.element.addEventListener("turbo:before-morph-element", this.keep)
    const stack = this.element.parentElement
    while (stack && stack.children.length > KEEP) stack.firstElementChild.remove()
    this.afterModal(() => {
      this.announce()
      this.start()
    })
    this.alertIfAway()
  }

  async alertIfAway() {
    if (!this.alertValue || (document.visibilityState === "visible" && document.hasFocus())) return
    try {
      if (await currentSubscription()) return // the push brings it
      await showLocalNotification(this.titleValue, { body: this.bodyValue, tag: this.element.dataset.tag, path: this.pathValue })
    } catch (error) {
      console.warn("Couldn't show a notification", error)
    }
  }

  disconnect() {
    this.element.removeEventListener("turbo:before-morph-element", this.keep)
    this.stopWaiting?.()
    clearTimeout(this.timer)
  }

  // Its visible words, not the buttons' names; "Actions available" when
  // there's more to it than Dismiss (an Open link).
  announce() {
    const body = this.element.querySelector(".toast-body")
    if (!body) return
    const parts = body.children.length ? [...body.children].map((part) => part.textContent.trim()) : [body.textContent.trim()]
    if (this.element.querySelector("a[href]")) parts.push("Actions available")
    announce(parts.filter(Boolean).join(". "))
  }

  start() {
    clearTimeout(this.timer)
    if (this.delayValue <= 0 || this.stopWaiting) return // no timer, or one starts when the dialog closes
    this.afterModal(() => { this.timer = setTimeout(() => this.dismiss(), this.delayValue) })
  }

  hold() {
    clearTimeout(this.timer)
  }

  dismiss() {
    clearTimeout(this.timer)
    // Dismissed from the keyboard: don't drop focus to the top of the page.
    // The next toast's Dismiss, else the one before, else the page.
    if (this.element.contains(document.activeElement)) {
      const toasts = [...document.querySelectorAll(".overlay-stack .toast")]
      const at = toasts.indexOf(this.element)
      const next = toasts[at + 1] || toasts[at - 1]
      const target = next?.querySelector('[data-action~="toast#dismiss"]') || document.getElementById("content")
      target?.focus({ preventScroll: true })
    }
    this.element.remove()
  }

  // Runs now, or once the open modal dialog closes.
  afterModal(callback) {
    this.stopWaiting?.()
    let modal = null
    try { modal = document.querySelector("dialog:modal") } catch {}
    if (!modal) return callback()
    const resume = () => { this.stopWaiting = null; this.afterModal(callback) }
    modal.addEventListener("close", resume, { once: true })
    this.stopWaiting = () => { modal.removeEventListener("close", resume); this.stopWaiting = null }
  }
}
