// Plays an element's CSS animation (set by `className`) again, without the
// old remove-class / read-offsetWidth / add-class forced reflow: adding the
// class starts it, a call while it runs restarts it (cancel, then play),
// and the class comes off when it ends, so next time starts fresh.
// (A finished animation isn't in getAnimations(), so it can't be replayed.)
export function restartAnimation(element, className) {
  element.classList.add(className)
  element.getAnimations()
    .filter((animation) => "animationName" in animation) // not its transitions
    .forEach((animation) => { animation.cancel(); animation.play() })
  const ended = (event) => {
    if (event.target !== element) return // a child's animation
    element.classList.remove(className)
    element.removeEventListener("animationend", ended)
  }
  element.addEventListener("animationend", ended)
}
