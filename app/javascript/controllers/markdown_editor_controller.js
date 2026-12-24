import { Controller } from "@hotwired/stimulus"
import { t } from "../lib/i18n"
import EasyMDE from "easymde"

// EasyMDE draws its buttons with Font Awesome from a CDN. The CSP blocks that
// (font-src and style-src are self), which left an empty toolbar, so the icons
// are drawn here. Keyed by toolbar item name.
const TOOLBAR_ICONS = {
  "bold": "M7 5h6a3.5 3.5 0 0 1 0 7H7zM7 12h7a3.5 3.5 0 0 1 0 7H7z",
  "italic": "M11 5h6M7 19h6M14 5l-4 14",
  "heading": "M6 5v14M18 5v14M6 12h12",
  "quote": "M6 17h3l2-4V7H5v6h3zM15 17h3l2-4V7h-6v6h3z",
  "unordered-list": "M9 6h11M9 12h11M9 18h11M4.5 6h.01M4.5 12h.01M4.5 18h.01",
  "ordered-list": "M10 6h10M10 12h10M10 18h10M4 5l1.5-1v5M4 14.5c0-2 3-2 3 0 0 1-3 2.5-3 3.5h3",
  "link": "M10 14a4 4 0 0 0 5.7 0l3-3A4 4 0 0 0 13 5.3l-1 1M14 10a4 4 0 0 0-5.7 0l-3 3A4 4 0 0 0 11 18.7l1-1",
  "preview": "M2.5 12S6 5.5 12 5.5 21.5 12 21.5 12 18 18.5 12 18.5 2.5 12 2.5 12zM12 14.5a2.5 2.5 0 1 0 0-5 2.5 2.5 0 0 0 0 5z",
  "side-by-side": "M4 5h16v14H4zM12 5v14",
  "fullscreen": "M4 9V4h5M20 9V4h-5M4 15v5h5M20 15v5h-5",
  "guide": "M12 21a9 9 0 1 0 0-18 9 9 0 0 0 0 18zM9.5 9.5a2.5 2.5 0 1 1 3.5 2.3c-.7.3-1 .8-1 1.7M12 16.5h.01"
}

export default class extends Controller {
  static targets = ["textarea"]
  static values = { placeholder: String }

  connect() {
    const placeholder = this.hasPlaceholderValue
      ? this.placeholderValue
      : t("js.markdown_editor.placeholder")

    this.editor = new EasyMDE({
      element: this.textareaTarget,
      spellChecker: false,
      autoDownloadFontAwesome: false,
      autosave: { enabled: false },
      toolbar: [
        "bold", "italic", "heading", "|",
        "quote", "unordered-list", "ordered-list", "|",
        "link", "|",
        "preview", "side-by-side", "fullscreen", "|",
        "guide"
      ],
      status: false,
      minHeight: "300px",
      placeholder: placeholder,
      renderingConfig: {
        singleLineBreaks: false,
        codeSyntaxHighlighting: false
      }
    })

    this.drawToolbarIcons()

    this.form = this.element.closest("form")
    if (this.form) {
      // Keep the reference so disconnect() can remove this exact listener —
      // otherwise a Turbo-cache restore re-runs connect() and stacks up a
      // duplicate submit handler on the same form every time.
      this.handleSubmit = () => { this.textareaTarget.value = this.editor.value() }
      this.form.addEventListener("submit", this.handleSubmit)
    }
  }

  drawToolbarIcons() {
    Object.entries(TOOLBAR_ICONS).forEach(([name, path]) => {
      const button = this.editor.toolbarElements?.[name]
      if (button) {
        button.innerHTML = `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="${path}"/></svg>`
      }
    })
  }

  disconnect() {
    if (this.form && this.handleSubmit) {
      this.form.removeEventListener("submit", this.handleSubmit)
    }
    if (this.editor) {
      this.editor.toTextArea()
      this.editor = null
    }
  }
}
