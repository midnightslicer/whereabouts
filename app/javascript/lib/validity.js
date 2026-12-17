// Keeps aria-invalid in step with :user-invalid, which the CSS shows (a red
// field once someone has been there and left it wrong, or tried to send the
// form). Screen readers don't hear :user-invalid by itself. Delegated from
// document, so every form, Turbo-rendered or not, is covered with no markup.
//
// A field gets aria-invalid="false" when it's first focused (Safari and
// Firefox otherwise call an empty required field invalid before anyone has
// typed), "true" while it's :user-invalid, and "false" again once fixed.
// An aria-invalid="true" from the server (field_error_proc) is left alone
// until the field is changed; the server checks it again on save.
const FIELD = "input:not([type=hidden]), select, textarea"
const supported = CSS.supports?.("selector(:user-invalid)")
const ours = new WeakSet() // aria-invalid is ours to set: we set it, or the field has been changed

function sync(field, changed = false) {
  if (!supported || !field.matches?.(FIELD)) return
  if (changed) ours.add(field)
  if (field.getAttribute("aria-invalid") === "true" && !ours.has(field)) return
  const invalid = field.matches(":user-invalid")
  field.setAttribute("aria-invalid", String(invalid))
  if (invalid) ours.add(field)
}

document.addEventListener("focusin", (event) => {
  if (!event.target.hasAttribute?.("aria-invalid")) sync(event.target)
})
// Leaving a field shows its error; a change that commits without leaving
// (checkboxes, radios, selects) does too; typing only ever clears one.
document.addEventListener("blur", (event) => sync(event.target), true)
document.addEventListener("change", (event) => sync(event.target, true), true)
document.addEventListener("input", (event) => {
  if (event.target.getAttribute?.("aria-invalid") === "true") sync(event.target, true)
}, true)
// A failed submit fires invalid on every failing field, even untouched ones
// (it doesn't bubble, hence capture).
document.addEventListener("invalid", (event) => sync(event.target), true)
// A reset clears :user-invalid after the event, so look again a beat later.
document.addEventListener("reset", (event) => {
  setTimeout(() => [...event.target.elements].forEach((field) => sync(field)))
}, true)
