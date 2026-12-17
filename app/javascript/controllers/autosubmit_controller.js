import { Controller } from "@hotwired/stimulus"

// Submits its form when a select changes (the household switcher, an
// admin's "lives at"). A pick with the mouse or a finger sends at once. A
// change made from the keyboard (arrow keys or typing a letter on a closed
// select change it straight away) waits for Enter or for leaving the field,
// so someone can arrow past options without being taken somewhere
// (WCAG 3.2.2).
const KEYED_WITHIN = 100 // ms between a key and the change it caused

export default class extends Controller {
  connect() {
    this.keyedAt = -Infinity
    this.waiting = false
    this.onKeydown = (event) => {
      if (event.key === "Enter") {
        if (this.waiting) { event.preventDefault(); this.send() }
      } else if (event.key !== "Tab") {
        this.keyedAt = event.timeStamp
      }
    }
    this.onFocusout = () => { if (this.waiting) this.send() }
    this.element.addEventListener("keydown", this.onKeydown)
    this.element.addEventListener("focusout", this.onFocusout)
  }

  disconnect() {
    this.element.removeEventListener("keydown", this.onKeydown)
    this.element.removeEventListener("focusout", this.onFocusout)
  }

  submit(event) {
    if (event && event.timeStamp - this.keyedAt < KEYED_WITHIN) {
      this.waiting = true
    } else {
      this.send()
    }
  }

  send() {
    this.waiting = false
    this.element.requestSubmit()
  }
}
