import { Controller } from "@hotwired/stimulus"

// Copy-to-clipboard for invite, password and wall links. The button shows
// "Copied" for a moment and the status target (visually hidden, role=status,
// next to the button rather than in it) says the same to screen readers.
// The clipboard API needs a secure context, so on a plain-http LAN install
// it's missing: then the old execCommand copy, which has to run straight
// from the click (before any await). If even that fails, the link is
// selected so it can be copied by hand.
export default class extends Controller {
  static targets = ["source", "button", "status"]

  copy() {
    const text = this.sourceTarget.value ?? this.sourceTarget.textContent
    if (!navigator.clipboard?.writeText) {
      this.legacyCopy(text) ? this.report("Copied") : this.selectForHand()
      return
    }
    navigator.clipboard.writeText(text).then(
      () => this.report("Copied"),
      () => (this.legacyCopy(text) ? this.report("Copied") : this.selectForHand())
    )
  }

  // A temporary read-only field (no keyboard pops up), selected and copied.
  legacyCopy(text) {
    const previousFocus = document.activeElement
    const field = Object.assign(document.createElement("textarea"), { value: text })
    field.setAttribute("readonly", "")
    field.style.cssText = "position:fixed;inset-block-start:0;opacity:0"
    document.body.append(field)
    field.select()
    field.setSelectionRange(0, text.length) // iOS ignores select() alone
    try {
      return document.execCommand("copy")
    } catch {
      return false
    } finally {
      field.remove()
      previousFocus?.focus({ preventScroll: true })
    }
  }

  selectForHand() {
    this.sourceTarget.focus?.()
    this.sourceTarget.select?.()
    this.report("Select and copy", "Copy failed. The link is selected: copy it from there.")
  }

  report(label, message = label) {
    const button = this.buttonTarget
    const original = button.dataset.label || button.textContent
    button.dataset.label = original
    button.textContent = label
    if (this.hasStatusTarget) {
      this.statusTarget.textContent = ""
      requestAnimationFrame(() => { this.statusTarget.textContent = message })
    }
    clearTimeout(this.timer)
    this.timer = setTimeout(() => {
      button.textContent = original
      if (this.hasStatusTarget) this.statusTarget.textContent = ""
    }, 2000)
  }

  disconnect() {
    clearTimeout(this.timer)
  }
}
