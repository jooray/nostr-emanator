import { Controller } from "@hotwired/stimulus"
import { Turbo } from "@hotwired/turbo-rails"

// Safety net behind the Turbo Stream on posts/show while a post or any of its
// reposts is still awaiting a signature. Broadcasts that fire between the
// redirect render and the ActionCable subscription (or while the tab is
// backgrounded to approve in Amber) are not replayed, so without this the page
// could sit showing "Awaiting signature" until a manual reload.
//
// Only attached while something is still awaiting_signature; once the server
// replaces #signing-progress with the locked/failed state this controller
// disconnects and polling stops.
export default class extends Controller {
  static values = {
    url: String,
    state: String,
    interval: { type: Number, default: 2000 },
    maxAttempts: { type: Number, default: 90 }
  }

  connect() {
    this.attempts = 0
    this.inFlight = false
    this.onVisibility = () => {
      if (document.visibilityState === "visible") this.check()
    }
    document.addEventListener("visibilitychange", this.onVisibility)
    this.schedule()
  }

  disconnect() {
    clearTimeout(this.timer)
    document.removeEventListener("visibilitychange", this.onVisibility)
  }

  schedule() {
    if (this.attempts >= this.maxAttemptsValue) return

    clearTimeout(this.timer)
    this.timer = setTimeout(() => this.check(), this.intervalValue)
  }

  async check() {
    if (this.inFlight || this.attempts >= this.maxAttemptsValue) return

    this.inFlight = true
    this.attempts += 1
    const sep = this.urlValue.includes("?") ? "&" : "?"
    const url = `${this.urlValue}${sep}state=${encodeURIComponent(this.stateValue || "")}`

    try {
      const response = await fetch(url, {
        headers: { Accept: "text/vnd.turbo-stream.html" }
      })
      if (response.status === 200) {
        Turbo.renderStreamMessage(await response.text())
        return
      }
      if (response.status === 204) {
        this.schedule()
      }
    } catch {
      this.schedule()
    } finally {
      this.inFlight = false
    }
  }
}
