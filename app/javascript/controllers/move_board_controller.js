import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"
import { restartAnimation } from "../lib/restart_animation"

// The pets "Where" board: tap chips to pick them and then tap the place (a
// house has three zones: inside, outside, penned up; Off property is a row
// at the bottom), or, with a mouse, drag a chip onto it. Touch doesn't
// drag: on a phone it fought with scrolling, so there it's tap, then tap.
// The step bar (`step`/`status`) always says what the next tap does.
// Each zone has one real button (move-zone-target) under its chips; the
// zone itself is just a labelled group.
// The chip moves at once and the move posts in the background
// (PetLocationsController#create, a turbo stream back with the flash); the
// household's live refresh then morphs the board to what was saved.
export default class extends Controller {
  static targets = ["zone", "comment", "status", "step", "noteButton"]
  static values = { url: String, noteUrl: String }

  connect() {
    this.notePlaceholder = this.hasCommentTarget ? this.commentTarget.placeholder : ""
    this.named = new Set() // chips carrying a view-transition-name (glide)
    this.listeners = new AbortController()
    const { signal } = this.listeners
    // A live refresh morphs the board back to what the server rendered.
    document.addEventListener("turbo:morph", () => this.update(), { signal })
    // A glide still running when it lands would leave a chip's snapshot
    // floating over the morphed board: finish it first.
    document.addEventListener("turbo:before-render", () => this.transition?.skipTransition(), { signal })
    this.update()
  }

  disconnect() {
    this.listeners.abort()
    this.endDrag()
  }

  // ---- Dragging ----

  press(event) {
    // Mouse only: a finger on a chip should scroll the page or pick it.
    if (event.button !== 0 || event.pointerType !== "mouse") return
    this.dragListeners?.abort()
    this.drag = { pet: event.currentTarget, x: event.clientX, y: event.clientY, id: event.pointerId, started: false }
    // On window, not captured: a morph can replace the chip mid-drag.
    this.dragListeners = new AbortController()
    const options = { signal: this.dragListeners.signal }
    window.addEventListener("pointermove", (e) => this.dragMove(e), options)
    window.addEventListener("pointerup", (e) => this.dragEnd(e), options)
    window.addEventListener("pointercancel", (e) => this.dragEnd(e), options)
  }

  dragMove(event) {
    const drag = this.drag
    if (!drag || event.pointerId !== drag.id) return
    if (!drag.started) {
      if (Math.hypot(event.clientX - drag.x, event.clientY - drag.y) < 6) return
      this.startDrag(drag)
    }
    event.preventDefault()
    drag.ghost.style.transform = `translate(${event.clientX - drag.offsetX}px, ${event.clientY - drag.offsetY}px)`
    const zone = this.zoneAt(event.clientX, event.clientY)
    if (zone !== drag.over) {
      drag.over?.classList.remove("is-over")
      zone?.classList.add("is-over")
      drag.over = zone
    }
  }

  startDrag(drag) {
    drag.started = true
    // Dragging a picked chip takes every picked one along.
    drag.pets = drag.pet.classList.contains("is-selected") ? this.selectedPets() : [ drag.pet ]
    const rect = drag.pet.getBoundingClientRect()
    drag.offsetX = drag.x - rect.left
    drag.offsetY = drag.y - rect.top
    const ghost = drag.pet.cloneNode(true)
    ghost.removeAttribute("id")
    ghost.classList.add("move-ghost")
    ghost.style.width = `${rect.width}px`
    if (drag.pets.length > 1) ghost.dataset.count = drag.pets.length
    document.body.append(ghost)
    drag.ghost = ghost
    drag.pets.forEach((pet) => pet.classList.add("is-dragging"))
    this.element.classList.add("is-dragging")
  }

  dragEnd(event) {
    const drag = this.drag
    if (!drag || event.pointerId !== drag.id) return
    if (drag.started) {
      // The click that follows a drag isn't a tap.
      this.justDragged = true
      setTimeout(() => { this.justDragged = false }, 0)
      const zone = event.type === "pointerup" ? this.zoneAt(event.clientX, event.clientY) : null
      const pets = drag.pets
      this.endDrag()
      if (zone) this.moveTo(zone, pets)
    } else {
      this.endDrag()
    }
  }

  endDrag() {
    this.dragListeners?.abort()
    this.dragListeners = null
    const drag = this.drag
    this.drag = null
    if (!drag?.started) return
    drag.ghost.remove()
    drag.over?.classList.remove("is-over")
    drag.pets.forEach((pet) => pet.classList.remove("is-dragging"))
    this.element.classList.remove("is-dragging")
  }

  zoneAt(x, y) {
    const zone = document.elementFromPoint(x, y)?.closest("[data-move-board-target~='zone']")
    return zone && this.element.contains(zone) ? zone : null
  }

  // ---- Tapping ----

  tapPet(event) {
    event.stopPropagation()
    if (this.justDragged) return
    const pet = event.currentTarget
    const picked = !pet.classList.contains("is-selected")
    pet.classList.toggle("is-selected", picked)
    pet.setAttribute("aria-pressed", picked)
    this.update()
  }

  // Cancel: put down whatever's picked.
  clear() {
    this.selectedPets().forEach((pet) => {
      pet.classList.remove("is-selected")
      pet.setAttribute("aria-pressed", "false")
    })
    this.update()
  }

  // The zone's own button (move-zone-target), so Enter and Space work too.
  tapZone(event) {
    const pets = this.selectedPets()
    if (pets.length === 0) return this.nudge()
    this.moveTo(event.currentTarget.closest("[data-move-board-target~='zone']"), pets)
  }

  selectedPets() {
    return [ ...this.element.querySelectorAll(".move-pet.is-selected") ]
  }

  // ---- Moving ----

  moveTo(zone, pets) {
    pets.forEach((pet) => {
      pet.classList.remove("is-selected")
      pet.setAttribute("aria-pressed", "false")
    })
    const moving = pets.filter((pet) => pet.parentElement !== zone)
    this.update()
    if (moving.length === 0) return
    this.glide(moving, () => moving.forEach((pet) => zone.append(pet)))
    // Opened from a pet's card (?pet_ids[]=…), the page comes up with that
    // pet picked. Once it's moved, drop that from the address: the live
    // refresh re-renders this address, and would pick it again.
    const url = new URL(window.location.href)
    if (url.searchParams.has("pet_ids[]")) {
      url.searchParams.delete("pet_ids[]")
      history.replaceState(history.state, "", url)
    }
    // No "Saving…" line: the toast that comes back says it's done.
    this.save(zone, moving)
  }

  // The chips glide to their new zone: a view transition in which only they
  // are named (their ids), and html.is-moving-pets takes the root out of it
  // so the rest of the page doesn't cross-fade. Without view transitions,
  // or with reduced motion, they land with a pop (is-moved) instead.
  glide(pets, move) {
    if (!document.startViewTransition || matchMedia("(prefers-reduced-motion: reduce)").matches) {
      move()
      // Moving the chip restarts its pop if it already had the class.
      pets.forEach((pet) => pet.classList.add("is-moved"))
      return
    }
    pets.forEach((pet) => {
      pet.style.viewTransitionName = pet.id
      this.named.add(pet)
    })
    document.documentElement.classList.add("is-moving-pets")
    // A tap during a glide starts a new one, which skips this one (its
    // chips jump to where they were going).
    const transition = document.startViewTransition(move)
    this.transition = transition
    transition.ready.catch(() => {})
    transition.finished.finally(() => {
      if (this.transition !== transition) return // the newer glide tidies up
      this.transition = null
      this.named.forEach((pet) => pet.style.removeProperty("view-transition-name"))
      this.named.clear()
      document.documentElement.classList.remove("is-moving-pets")
    })
  }

  async save(zone, pets) {
    const body = new FormData()
    pets.forEach((pet) => body.append("check_in[pet_ids][]", pet.dataset.petId))
    if (zone.dataset.offProperty) {
      body.append("check_in[off_property]", "1")
    } else {
      body.append("check_in[location_id]", zone.dataset.locationId)
      if (zone.dataset.spot) body.append("check_in[spot]", zone.dataset.spot)
      body.append("check_in[penned]", zone.dataset.penned || "0")
    }
    const comment = this.hasCommentTarget ? this.commentTarget.value.trim() : ""
    if (comment) body.append("check_in[comment]", comment)

    try {
      const response = await fetch(this.urlValue, {
        method: "POST",
        body,
        credentials: "same-origin",
        signal: AbortSignal.timeout(15000), // a dead connection says so
        headers: {
          Accept: "text/vnd.turbo-stream.html",
          "X-CSRF-Token": document.querySelector("meta[name='csrf-token']")?.content || ""
        }
      })
      const html = await response.text()
      if (html) Turbo.renderStreamMessage(html)
      if (!response.ok) throw new Error(`HTTP ${response.status}`)
      if (this.hasCommentTarget) this.commentTarget.value = ""
      // A note typed next is about this move (saveNote).
      this.lastMove = { ids: pets.map((pet) => pet.dataset.petId), names: pets.map((pet) => this.nameOf(pet)) }
      this.update()
    } catch (error) {
      console.warn("Couldn't save the move", error)
      this.say("Couldn't save that. Check the connection and try again.")
      // Put the board back to what's actually saved.
      Turbo.visit(window.location.href, { action: "replace" })
    }
  }

  // ---- Notes ----

  // The note form's submit (Enter in the box, or Save note), or just
  // leaving the box (clicking Done, say). With pets picked the note waits
  // for the place to be tapped (it goes with that move); otherwise it's
  // added to the move just made. The form never submits for real.
  saveNote(event) {
    const leaving = event?.type === "change"
    if (!leaving) event?.preventDefault()
    if (this.pendingNote) return this.pendingNote // Enter can fire change and submit
    const typed = this.hasCommentTarget && this.commentTarget.value.trim() !== ""
    if (this.selectedPets().length > 0) return leaving || this.say("The note goes with this move: now tap where they are.")
    if (!this.lastMove || (leaving && !typed)) return leaving || this.nudge()
    this.pendingNote = this.postNote().finally(() => { this.pendingNote = null })
    return this.pendingNote
  }

  async postNote() {
    const body = new FormData()
    this.lastMove.ids.forEach((id) => body.append("pet_ids[]", id))
    body.append("comment", this.commentTarget.value.trim())
    try {
      const response = await fetch(this.noteUrlValue, {
        method: "POST",
        body,
        credentials: "same-origin",
        signal: AbortSignal.timeout(15000),
        headers: {
          Accept: "text/vnd.turbo-stream.html",
          "X-CSRF-Token": document.querySelector("meta[name='csrf-token']")?.content || ""
        }
      })
      const html = await response.text()
      if (html) Turbo.renderStreamMessage(html)
      if (!response.ok) throw new Error(`HTTP ${response.status}`)
      this.commentTarget.value = ""
    } catch (error) {
      console.warn("Couldn't save the note", error)
      this.say("Couldn't save the note. Check the connection and try again.")
    }
  }

  // ---- Leaving ----

  // Done goes back where you came from. Turbo numbers its history entries,
  // so above 0 there's a page of ours to go back to; otherwise (opened from
  // a link or a fresh tab) the link's own href, the Pets page.
  // A note still in the box is saved first (the box's change event may
  // already be posting it), so leaving doesn't lose it.
  async done(event) {
    event.preventDefault()
    const href = event.currentTarget.href
    if (this.pendingNote) await this.pendingNote
    else if (this.lastMove && this.hasCommentTarget && this.commentTarget.value.trim()) await this.saveNote()
    if ((history.state?.turbo?.restorationIndex || 0) > 0) history.back()
    else Turbo.visit(href)
  }

  // ---- The step bar ----

  // "Tap the pets you're moving." until something's picked, then
  // "Rex picked: now tap where he is." with Cancel.
  update() {
    const names = this.selectedPets().map((pet) => this.nameOf(pet)).filter(Boolean)
    if (this.hasStepTarget) this.stepTarget.classList.toggle("is-active", names.length > 0)
    this.updateNote(names)
    if (names.length === 0) return this.say("Tap the pets you're moving.")
    const who = names.length <= 3 ? this.sentence(names) : `${names.length} pets`
    this.say(`${who} picked: now tap where ${names.length === 1 ? "it is" : "they are"}.`)
  }

  // The note box says where a note will go: with the move being made,
  // onto the one just made (with a Save note button), or the next one.
  updateNote(picked) {
    if (!this.hasCommentTarget) return
    const after = picked.length === 0 && this.lastMove
    this.commentTarget.placeholder = picked.length > 0 ? "Note to go with this move (optional)"
      : after ? `Add a note to ${this.sentence(this.lastMove.names)}'s move, e.g. At the vet`
      : this.notePlaceholder
    if (this.hasNoteButtonTarget) this.noteButtonTarget.hidden = !after
  }

  nameOf(pet) {
    return pet.querySelector(".move-pet-name")?.textContent.trim()
  }

  // A place tapped with nothing picked: point at the step bar.
  nudge() {
    this.say("Tap a pet first, then the place.")
    if (!this.hasStepTarget) return
    restartAnimation(this.stepTarget, "is-nudged")
  }

  sentence(names) {
    return names.length < 3 ? names.join(" and ") : `${names.slice(0, -1).join(", ")} and ${names.at(-1)}`
  }

  say(text) {
    if (this.hasStatusTarget) this.statusTarget.textContent = text
  }
}
