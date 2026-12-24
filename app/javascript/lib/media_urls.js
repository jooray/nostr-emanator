// Finding, and taking out, the media links in a post's text.

// What counts as the URL has to match Nostr::MediaTags::URL and TRAILING: the
// server looks a description up by it.
const URL_TOKEN = /https?:\/\/[^\s<>"]+/g
const TRAILING = /[.,;:!?)\]}'*_]+$/

export function mediaUrls(text) {
  const urls = ((text || "").match(URL_TOKEN) || []).map((url) => url.replace(TRAILING, ""))
  return [...new Set(urls)].filter((url) => /\.(jpg|jpeg|png|gif|webp|mp4|webm|mov)$/i.test(path(url)))
}

export function isVideo(url) {
  return /\.(mp4|webm|mov)$/i.test(path(url))
}

function path(url) {
  return url.split(/[?#]/)[0]
}

// Removes every occurrence with the whitespace around it, leaving what used to
// separate the neighbours: a blank line stays a blank line.
export function removeUrl(text, url) {
  const escaped = url.replace(/[.*+?^${}()|[\]\\]/g, "\\$&")
  return text
    .replace(new RegExp(`(\\s*)${escaped}(?=[.,;:!?)\\]}'*_]*(?:[\\s<>"]|$))(\\s*)`, "g"), (_match, before, after, offset, whole) => {
      if (offset === 0 && before === "") return ""
      if (offset + _match.length === whole.length) return ""
      return lines(before) >= lines(after) ? before : after
    })
}

function lines(space) {
  return space.split("\n").length * 1000 + space.length
}
