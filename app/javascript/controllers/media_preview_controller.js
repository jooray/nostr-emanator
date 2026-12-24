import { Controller } from "@hotwired/stimulus"
import { t } from "../lib/i18n"
import { mediaUrls, isVideo, removeUrl } from "../lib/media_urls"

// Shows the images and videos linked in the text. In the composer
// (`editable`) each one also gets a description field, the servers it was
// stored on, and a button that takes it out of the text.
//
// Tiles are kept between updates: this runs on every keystroke, and rebuilding
// them would restart a playing video and drop a half-written description.
export default class extends Controller {
  static targets = ["content", "preview"]
  // uploads: { url: { servers: [host], skipped: [host], metadataRemoved } }
  // alts: { url: text }. altName: name of the form field, e.g. post[media_alts]
  static values = { editable: Boolean, uploads: Object, alts: Object, altName: String }

  connect() {
    // Turbo can restore a snapshot that already contains our tiles.
    if (this.hasPreviewTarget) this.previewTarget.replaceChildren()
    this.tiles = new Map()
    this.uploads = new Map(Object.entries(this.uploadsValue))
    this.alts = new Map(Object.entries(this.altsValue))
    this.updatePreview()
  }

  updatePreview() {
    if (!this.hasPreviewTarget) return
    const urls = this.hasContentTarget ? mediaUrls(this.contentTarget.value) : []

    this.tiles.forEach((tile, url) => {
      if (urls.includes(url)) return
      // The link may come back: cut and pasted elsewhere, or being typed next to.
      const field = tile.querySelector("input")
      if (field) this.alts.set(url, field.value)
      tile.remove()
      this.tiles.delete(url)
    })
    urls.forEach((url) => {
      if (!this.tiles.has(url)) this.tiles.set(url, this.buildTile(url))
    })

    const single = urls.length === 1
    this.previewTarget.className = urls.length === 0 ? "" :
      single ? "mt-4" : `mt-4 grid gap-3 ${this.editableValue ? "grid-cols-1 sm:grid-cols-2" : "grid-cols-2"}`
    urls.forEach((url, index) => {
      const tile = this.tiles.get(url)
      this.fit(tile.querySelector("img, video"), single)
      // Moving a node that is already in place would pause its video.
      if (this.previewTarget.children[index] !== tile) this.previewTarget.insertBefore(tile, this.previewTarget.children[index] || null)
    })
  }

  // blossom-upload:attached, sent just before the URL goes into the text.
  attached({ detail }) {
    this.uploads.set(detail.url, detail)
  }

  remove({ params: { url } }) {
    const field = this.contentTarget
    field.value = removeUrl(field.value, url)
    field.dispatchEvent(new Event("input", { bubbles: true }))
    field.focus()
  }

  // Show every image whole: a cropped strip of a tall screenshot tells you
  // nothing about what will be posted. One item keeps its own shape; several
  // share equal tiles with the picture fitted inside (letterboxed).
  fit(media, single) {
    media.className = single
      ? "rounded-lg max-h-96 max-w-full w-auto"
      : `rounded-lg h-56 w-full ${media.tagName === "VIDEO" ? "bg-black" : "object-contain bg-black/5 dark:bg-white/5"}`
  }

  // DOM calls, not innerHTML: a URL with a stray quote stays a URL.
  buildTile(url) {
    const tile = el("div", "min-w-0")
    tile.append(isVideo(url) ? this.video(url) : this.image(url))
    if (this.editableValue) tile.append(this.controls(url))
    return tile
  }

  image(url) {
    const link = el("a", "block")
    link.href = url
    link.target = "_blank"
    link.rel = "noopener"
    const img = document.createElement("img")
    img.src = url
    img.alt = this.alts.get(url) || ""
    img.loading = "lazy"
    link.append(img)
    return link
  }

  video(url) {
    const video = document.createElement("video")
    video.src = url
    video.controls = true
    video.playsInline = true
    video.preload = "metadata"
    return video
  }

  controls(url) {
    const box = el("div", "mt-2")

    const alt = document.createElement("input")
    alt.type = "text"
    alt.name = `${this.altNameValue}[${url}]`
    alt.value = this.alts.get(url) || ""
    alt.maxLength = 1000
    alt.placeholder = t("js.media_preview.alt_placeholder")
    alt.setAttribute("aria-label", t("js.media_preview.alt_placeholder"))
    alt.className = "w-full rounded-lg border border-gray-200 dark:border-[color:var(--color-rule-dark)] bg-white dark:bg-gray-900 text-gray-900 dark:text-gray-100 px-3 py-2 text-sm placeholder-gray-400 dark:placeholder-gray-500"

    const notes = el("div", "min-w-0 flex-1 space-y-1 py-2 text-xs text-gray-500 dark:text-gray-400 break-words")
    const upload = this.uploads.get(url)
    if (upload?.servers?.length) notes.append(el("p", "", t("js.media_preview.stored_on", { servers: upload.servers.join(", ") })))
    if (upload?.skipped?.length) notes.append(el("p", "", t("js.media_preview.not_on", { servers: upload.skipped.join(", ") })))
    if (upload?.metadataRemoved === false) notes.append(el("p", "text-red-600 dark:text-red-400", t("js.media_preview.metadata_kept")))

    const button = el("button", "shrink-0 px-2 py-2 text-sm text-red-600 dark:text-red-400 hover:underline cursor-pointer", t("js.media_preview.remove"))
    button.type = "button"
    button.dataset.action = "media-preview#remove"
    button.dataset.mediaPreviewUrlParam = url

    const row = el("div", "flex items-start gap-3")
    row.append(notes, button)
    box.append(alt, row)
    return box
  }
}

function el(tag, className, text) {
  const node = document.createElement(tag)
  node.className = className
  if (text != null) node.textContent = text
  return node
}
