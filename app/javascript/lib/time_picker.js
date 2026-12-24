// A 24-hour hour typed into flatpickr's 12-hour field.
//
// flatpickr reads "14" as 2 and keeps whatever AM/PM stood there, so 14 became
// 2 AM. This moves AM/PM as the digits arrive, before flatpickr reads the field
// (on blur, Enter or a tap elsewhere), so every way of leaving it gets the same
// answer: 13–23 is PM, 0 is AM (12 AM), and 1–12 keeps what was there when the
// typing began — also when it only passes through another value, as in "0", "09".
export function meridiemOnTyping(picker) {
  const { hourElement: hour, amPM, calendarContainer: calendar } = picker
  if (!hour || !amPM) return

  const [ AM, PM ] = picker.l10n.amPM
  let before = null
  const read = () => parseInt(hour.value.slice(-2), 10) % 24

  hour.addEventListener("input", () => {
    before ??= amPM.textContent
    const typed = read()
    amPM.textContent = typed > 12 ? PM : typed === 0 ? AM : before
  })

  // Clicking or coming back to the field starts a new entry.
  const settle = () => { before = null }
  hour.addEventListener("focus", settle)
  calendar.addEventListener("click", settle, true)

  // The arrow keys step from what is in the field, and flatpickr knows how to
  // step only from a 12-hour value.
  calendar.addEventListener("keydown", (event) => {
    if (event.target !== hour || !["ArrowUp", "ArrowDown"].includes(event.key)) return
    settle()
    const typed = read()
    if (!Number.isNaN(typed)) hour.value = String(typed % 12 || 12).padStart(2, "0")
  }, true)
}

// flatpickr selects the hour or minute on click so that typing replaces it, but
// on iOS the tap then puts the caret back inside the old digits and "14" typed
// into "09" becomes "0149". Selecting once more after the tap settles it.
export function selectOnTap(picker) {
  [ picker.hourElement, picker.minuteElement ].filter(Boolean).forEach((input) => {
    input.addEventListener("click", () => setTimeout(() => {
      if (document.activeElement === input) input.select()
    }))
  })
}
