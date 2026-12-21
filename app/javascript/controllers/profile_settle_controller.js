import { Controller } from "@hotwired/stimulus"

// A freshly paired account opens before its kind-0 profile has come back from
// the relays: FetchAccountProfileJob fetches it in the background and broadcasts
// the account header when it lands. A broadcast only reaches pages that are
// already subscribed to the stream though, so one that arrives while the account
// page is still loading is lost — and the header would keep saying "Unnamed
// account" until a manual reload.
//
// So while the profile is missing the header asks for itself instead: the
// server renders the same partial with one attempt fewer, and hands the count
// back down in `data-profile-settle-attempts-value`. The poll therefore always
// terminates, never runs for a profile that is already known, and stops the
// moment the header comes back with a name in it (the new render no longer
// carries this controller).
export default class extends Controller {
  static values = {
    url: String,
    attempts: { type: Number, default: 0 },
    interval: { type: Number, default: 1500 }
  }

  connect() {
    if (this.attemptsValue <= 0) return

    this.timer = setTimeout(() => this.check(), this.intervalValue)
  }

  disconnect() {
    clearTimeout(this.timer)
  }

  async check() {
    // The replacement is the whole header, this element included: what comes
    // back decides whether there is anything left to wait for.
    const url = `${this.urlValue}?attempts=${this.attemptsValue - 1}`

    try {
      const response = await fetch(url, { headers: { Accept: "text/html" } })
      if (!response.ok) return

      this.element.outerHTML = await response.text()
    } catch {
      // Offline, or the tab is going away. The header keeps its fallback and
      // the broadcast path stays live, so there is nothing to recover here.
    }
  }
}
