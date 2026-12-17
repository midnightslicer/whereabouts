import { Controller } from "@hotwired/stimulus"

// Tile pickers (pick pets, pick a place): the submit button counts what's picked ("Feed 2 pets"), so it's clear what
// will happen before it does. Details (feeding notes) for pets that aren't
// picked are hidden once anything is picked. With nothing picked the button
// still works: the browser stops the send and says why ("Pick at least one
// pet", set on the first tile) and the tile shows as invalid. Without JS the
// checkboxes still work, every note shows and the server says the same.
export default class extends Controller {
  static targets = ["option", "submit", "detail"]
  static values = { verb: String, noun: { type: String, default: "pet" } }

  connect() {
    this.update()
  }

  update() {
    const picked = this.optionTargets.filter((box) => box.checked).map((box) => box.value)
    this.detailTargets.forEach((detail) => {
      detail.hidden = picked.length > 0 && !picked.includes(detail.dataset.petId)
    })

    const count = picked.length
    this.optionTargets[0]?.setCustomValidity(count ? "" : `Pick at least one ${this.nounValue}`)

    if (!this.hasSubmitTarget || !this.verbValue) return
    const label = this.submitTarget.querySelector("span") || this.submitTarget
    label.textContent = count
      ? `${this.verbValue} ${count} ${this.nounValue}${count === 1 ? "" : "s"}`
      : `${this.verbValue}…`
  }
}
