import { Controller } from "@hotwired/stimulus"

// Whereabouts Wrapped (wrapped/show): one page at a time. Tap to go on, the
// left edge (or the arrow, or a swipe) to go back; arrow keys too. Showing a
// page un-hides it, which is what starts its CSS animations, and they start
// over each time. Numbers with data-count count up. Reaching the last page
// of your own says you've watched it, and the answer is the mailboxes with
// everyone's that you may now open.
const UNTIE = 2500 // the package opening, before the next page
const LEAVE = 420

export default class extends Controller {
  static targets = ["page", "stop", "back", "next"]
  static values = { url: String }

  connect() {
    this.index = 0
    this.calm = window.matchMedia("(prefers-reduced-motion: reduce)")
    this.show(0, { focus: false })
  }

  disconnect() {
    clearTimeout(this.untying)
    clearTimeout(this.leaving)
    cancelAnimationFrame(this.counting)
  }

  tap(event) {
    if (this.swiped || event.target.closest("a, button")) { this.swiped = false; return }
    const box = this.element.getBoundingClientRect()
    if (event.clientX - box.left < box.width * 0.28 && this.index > 0) this.back()
    else this.next()
  }

  key(event) {
    if (event.metaKey || event.ctrlKey || event.altKey) return
    if (event.key === "ArrowRight") this.next()
    else if (event.key === "ArrowLeft") this.back()
    else if (event.key === " " && !event.target.closest("a, button")) { event.preventDefault(); this.next() }
  }

  touch(event) {
    this.swiped = false
    this.start = event.touches.length === 1 ? event.touches[0] : null
  }

  swipe(event) {
    const end = event.changedTouches[0]
    if (!this.start || !end) return
    const across = end.clientX - this.start.clientX
    if (Math.abs(across) < 50 || Math.abs(across) < Math.abs(end.clientY - this.start.clientY) * 1.5) return
    this.swiped = true // the click that may follow isn't a tap
    setTimeout(() => { this.swiped = false }, 400)
    across < 0 ? this.next() : this.back()
  }

  next() {
    const page = this.pageTargets[this.index]
    if (page.dataset.page === "cover" && !this.calm.matches) {
      if (this.untying) return
      page.classList.add("is-open")
      this.untying = setTimeout(() => { this.untying = null; this.show(this.index + 1) }, UNTIE)
    } else if (this.index < this.pageTargets.length - 1) {
      this.show(this.index + 1)
    }
  }

  back() {
    clearTimeout(this.untying)
    this.untying = null
    if (this.index > 0) this.show(this.index - 1)
  }

  show(index, { focus = true } = {}) {
    const old = this.pageTargets[this.index]
    const page = this.pageTargets[index]
    clearTimeout(this.leaving)
    // Which way they're going: a page you go back to returns the way it left.
    this.element.dataset.going = index < this.index ? "back" : "on"
    this.pageTargets.forEach((other) => {
      other.classList.remove("is-leaving")
      if (other !== old && other !== page) other.hidden = true
    })
    if (old !== page) {
      if (this.calm.matches) {
        old.hidden = true
      } else {
        old.classList.add("is-leaving")
        this.leaving = setTimeout(() => { old.hidden = true; old.classList.remove("is-leaving") }, LEAVE)
      }
    }
    page.classList.remove("is-open")
    page.hidden = false
    this.index = index

    this.element.style.setProperty("--at", index)
    this.element.dataset.showing = page.dataset.page
    this.stopTargets.forEach((stop, i) => stop.classList.toggle("is-past", i <= index))
    this.backTarget.hidden = index === 0
    this.nextTarget.hidden = index === this.pageTargets.length - 1
    document.querySelector("meta[name='theme-color']")?.setAttribute("content", getComputedStyle(page).backgroundColor)
    if (focus) page.focus({ preventScroll: true })
    this.countUp(page)
    if (index === this.pageTargets.length - 1) this.finish(page)
  }

  // The real number is in the page all along; this only rolls up to it.
  countUp(page) {
    cancelAnimationFrame(this.counting)
    this.settle?.()
    if (this.calm.matches) return
    const numbers = [...page.querySelectorAll("[data-count]")].map((element) => ({ element, to: Number(element.dataset.count), text: element.textContent }))
    if (!numbers.length) return
    this.settle = () => { numbers.forEach(({ element, text }) => { element.textContent = text }); this.settle = null }
    const start = performance.now() + 350
    const tick = (now) => {
      const t = Math.min(Math.max((now - start) / 1100, 0), 1)
      if (t === 1) return this.settle?.()
      const eased = 1 - (1 - t) ** 4
      numbers.forEach(({ element, to }) => { element.textContent = Math.round(to * eased).toLocaleString("en-US") })
      this.counting = requestAnimationFrame(tick)
    }
    this.counting = requestAnimationFrame(tick)
  }

  async finish(page) {
    if (!this.urlValue || this.finished) return
    this.finished = true
    try {
      const response = await fetch(this.urlValue, {
        method: "POST",
        credentials: "same-origin",
        headers: { "X-CSRF-Token": document.querySelector("meta[name='csrf-token']")?.content || "" }
      })
      if (!response.ok) throw new Error(`HTTP ${response.status}`)
      page.innerHTML = await response.text()
    } catch (error) {
      this.finished = false // tried again next time they get here
      console.warn("Couldn't open the mailboxes", error)
    }
  }
}
