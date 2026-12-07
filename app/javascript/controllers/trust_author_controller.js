import { Controller } from "@hotwired/stimulus"
import { t } from "../lib/i18n"

// "Not spam": adds the author to the user's local allowlist. The server then
// re-renders the list over the Turbo stream, which moves every interaction of
// theirs up among the trusted ones.
export default class extends Controller {
  static values = { url: String, pubkey: String }

  async trust(event) {
    const button = event.currentTarget
    button.disabled = true
    try {
      const response = await fetch(this.urlValue, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          "X-CSRF-Token": document.querySelector('meta[name="csrf-token"]')?.content
        },
        body: JSON.stringify({ pubkey: this.pubkeyValue })
      })
      if (!response.ok) throw new Error(String(response.status))
      button.textContent = t("js.trust_author.trusted")
    } catch {
      button.disabled = false
      button.textContent = t("js.trust_author.failed")
    }
  }
}
