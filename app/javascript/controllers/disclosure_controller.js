import { Controller } from "@hotwired/stimulus"

// A <details> that keeps whatever the user did with it while Turbo morphs the
// page underneath. Live refreshes re-render the section closed; without this,
// every broadcast would snap it shut in the middle of reading.
export default class extends Controller {
  keep(event) {
    if (event.target === this.element && event.detail?.attributeName === "open") {
      event.preventDefault()
    }
  }
}
