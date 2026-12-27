// Controllers only some pages use, fetched when a page first has one, so
// the board doesn't download the photo cropper. Each import() is a file of
// its own (esbuild --splitting), kept by the browser like the rest; pages
// that will need one say so with script_preload_tag (AssetsHelper), so it
// arrives alongside application.js.
const GROUPS = [
  {
    names: ["passkey-login", "passkey-register", "passkey-signup", "passkey-hint", "color-picker", "clipboard", "push"],
    load: () => import("../bundles/account")
  },
  {
    names: ["move-board"],
    load: () => import("../bundles/board")
  },
  {
    names: ["photo-upload"],
    load: () => import("../bundles/photo")
  },
  {
    names: ["wall-fit", "wall-drift"],
    load: () => import("../bundles/wall")
  },
  {
    names: ["wrapped", "wrapped-popup"],
    load: () => import("../bundles/wrapped")
  }
]

export function registerLazily(application) {
  const check = () => {
    for (const group of GROUPS) {
      if (group.loading || !group.names.some((name) => document.querySelector(`[data-controller~="${name}"]`))) continue
      group.loading = group.load().then(
        ({ register }) => register(application),
        (error) => {
          group.loading = null // tried again on the next page or refresh
          console.warn("Couldn't load part of the app", error)
        }
      )
    }
  }
  check()
  // Every page change and live refresh; turbo:load also follows the first page.
  document.addEventListener("turbo:load", check)
  document.addEventListener("turbo:render", check)
}
