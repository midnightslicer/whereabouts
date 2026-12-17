// Says something to screen readers without moving focus: ariaNotify where
// the browser has it, else the page's one polite live region (#announcer in
// layouts/application, empty on load and permanent across visits). Clearing
// it first and writing on the next frame makes a repeated message count as
// new; the no-break space does the same for VoiceOver, which skips a
// message identical to the last one.
let last = ""

export function announce(message) {
  message = message?.replace(/\s+/g, " ").trim()
  if (!message) return
  if (typeof document.ariaNotify === "function") {
    document.ariaNotify(message)
    return
  }
  const region = document.getElementById("announcer")
  if (!region) return
  if (message === last) message += " "
  last = message
  region.textContent = ""
  requestAnimationFrame(() => { region.textContent = message })
}
