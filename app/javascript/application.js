// Entry point for the build script in your package.json
import { Turbo } from "@hotwired/turbo-rails"
import "./controllers"

// On a visit to a page seen before, Turbo paints its cached copy at once
// (the preview: phones never prefetch, so this is what makes a tap feel
// instant) and then the fresh page. Replacing the preview would play every
// entrance animation a second time, a jitter; morphing the fresh page into
// it keeps the elements, so they animate once and only what changed updates.
let previewShown = false
document.addEventListener("turbo:visit", () => { previewShown = false })
document.addEventListener("turbo:before-render", (event) => {
  const isPreview = document.documentElement.hasAttribute("data-turbo-preview")
  if (!isPreview && previewShown && event.detail.renderMethod === "replace") {
    event.detail.render = (currentBody, newBody) => Turbo.morphBodyElements(currentBody, newBody)
  }
  previewShown = isPreview
})

// A morph refresh sets every attribute back to the server's copy, which
// would shut any <details> someone has open (a menu, a "more" section):
// opening and closing one is theirs to decide. It would also take the
// tabindex off a heading focused after a visit (below), which drops focus
// to the top of the page.
document.addEventListener("turbo:before-morph-attribute", (event) => {
  const { attributeName } = event.detail
  if (event.target instanceof HTMLDetailsElement && attributeName === "open") event.preventDefault()
  if (attributeName === "tabindex" && event.target === document.activeElement) event.preventDefault()
})

// After following a link to a new page, put focus on its heading, so a
// screen reader starts reading there (as it does on a full page load)
// rather than wherever the old page left it, and Tab carries on from the
// top of the content. Only for visits to a new page ("advance"): never for
// back/forward, redirects back to the same page or live refreshes, which
// keep your place. A page that focuses a field itself (autofocus) wins.
let advanced = false
let firstLoad = true
// Turbo's own test for which [autofocus] it focuses: not in a closed
// dialog (the confirm and What's new dialogs have one each), shut
// <details> or anything hidden or inert.
const autofocused = () => [...document.querySelectorAll("[autofocus]")]
  .some((element) => !element.closest("[inert], [hidden], details:not([open]), dialog:not([open])"))
document.addEventListener("turbo:visit", (event) => { advanced = event.detail.action === "advance" })
document.addEventListener("turbo:load", () => {
  const moveFocus = advanced && !firstLoad
  advanced = false
  firstLoad = false
  if (!moveFocus || autofocused()) return
  const heading = [...document.querySelectorAll("main h1")].find((h1) => !h1.closest("dialog")) // not the crop dialog's
  const target = heading || document.querySelector("main")
  if (!target) return
  if (!target.hasAttribute("tabindex")) target.setAttribute("tabindex", "-1")
  target.focus({ preventScroll: true })
})

// data-turbo-confirm asks in the app's own dialog (layouts/_confirm), not
// the browser's confirm box: the message, and a button named for what the
// form does ("Delete", "Remove"), with Cancel focused. Resolves true only
// for that button; Cancel, Escape or a tap outside is no.
Turbo.config.forms.confirm = (message, _form, submitter) => {
  const dialog = document.getElementById("confirm")
  if (!dialog || typeof dialog.showModal !== "function") return Promise.resolve(window.confirm(message))
  if (dialog.open) return Promise.resolve(false)
  const label = submitter?.textContent.replace(/\s+/g, " ").trim() ||
    submitter?.getAttribute("title") || submitter?.getAttribute("aria-label") || "OK"
  dialog.querySelector("[data-confirm-message]").textContent = message
  dialog.querySelector("[data-confirm-button]").textContent = label
  dialog.returnValue = ""
  return new Promise((resolve) => {
    dialog.addEventListener("close", () => {
      resolve(dialog.returnValue === "confirm")
      dialog.returnValue = ""
    }, { once: true })
    dialog.showModal()
  })
}

// Tap outside a modal dialog to close it: closedby="any" does it natively;
// this stands in where the browser doesn't support that yet (Safari). A
// press and release both outside the box, so a drag that starts inside
// (selecting text) and ends on the backdrop doesn't close it.
if (!("closedBy" in HTMLDialogElement.prototype)) {
  const outside = (event, dialog) => {
    const box = dialog.getBoundingClientRect()
    return event.clientX < box.left || event.clientX > box.right || event.clientY < box.top || event.clientY > box.bottom
  }
  let pressedOutside = null
  document.addEventListener("pointerdown", (event) => {
    const dialog = event.target
    pressedOutside = dialog instanceof HTMLDialogElement && dialog.open && dialog.getAttribute("closedby") === "any" && outside(event, dialog) ? dialog : null
  })
  document.addEventListener("pointerup", (event) => {
    const dialog = pressedOutside
    pressedOutside = null
    if (dialog && event.target === dialog && outside(event, dialog)) dialog.close()
  })
}

// Over https these cookies are marked secure, like the app's own.
const secureCookie = location.protocol === "https:" ? "; secure" : ""

// Tell the server which time zone this browser is in, so "fed today" and
// times on screen follow the viewer's clock (ApplicationController#use_browser_time_zone).
try {
  const zone = Intl.DateTimeFormat().resolvedOptions().timeZone
  if (zone) document.cookie = `tz=${encodeURIComponent(zone)}; path=/; max-age=31536000; samesite=lax${secureCookie}`
} catch {}

// And whether it's in dark mode, so the installed app's manifest can match
// its system bars to the page (PwaController#manifest).
const darkMode = window.matchMedia("(prefers-color-scheme: dark)")
const rememberScheme = () => {
  document.cookie = `scheme=${darkMode.matches ? "dark" : "light"}; path=/; max-age=31536000; samesite=lax${secureCookie}`
}
rememberScheme()
darkMode.addEventListener("change", rememberScheme)

// The service worker (PwaController), shared by the app and the installable
// wall. Only pages that link a manifest register it. Needs a secure
// context: https, or http://localhost while developing.
if ("serviceWorker" in navigator && window.isSecureContext && document.querySelector('link[rel="manifest"]')) {
  window.addEventListener("load", () => {
    navigator.serviceWorker.register("/service-worker.js", { scope: "/" }).catch((error) => {
      console.warn("Service worker registration failed", error)
    })
  })

  // A tapped notification, when the worker couldn't navigate this window
  // itself (see notificationclick in the worker).
  navigator.serviceWorker.addEventListener("message", (event) => {
    if (event.data?.type !== "visit") return
    const url = new URL(event.data.url, window.location.origin)
    if (url.origin === window.location.origin) Turbo.visit(url.href)
  })
}
