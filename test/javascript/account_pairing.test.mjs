// The pairing page's poller, bundled as in `yarn build` and run without a browser.
// Run with `yarn test:js`.
import { test, mock } from "node:test"
import assert from "node:assert/strict"
import { build } from "esbuild"

const { outputFiles } = await build({
  entryPoints: ["app/javascript/controllers/account_pairing_controller.js"],
  bundle: true, format: "esm", write: false
})
const { default: Controller } = await import(`data:text/javascript;base64,${Buffer.from(outputFiles[0].contents).toString("base64")}`)

globalThis.document = { getElementById: () => null, querySelector: () => null }

// Polls three times against a server that always gives `response`.
async function poll(response) {
  mock.timers.enable({ apis: ["setInterval"] })
  const fetched = globalThis.fetch = mock.fn(async () => response)
  const page = Object.create(Controller.prototype, {
    pollUrlValue: { value: "/poll" }, hasStatusTarget: { value: true }, statusTarget: { value: { innerHTML: "" } }
  })
  page.startPolling()
  for (let i = 0; i < 3; i++) {
    mock.timers.tick(2000)
    await new Promise(setImmediate)
  }
  page.stopPolling()
  mock.timers.reset()
  return { polls: fetched.mock.callCount(), options: fetched.mock.calls[0].arguments[1], html: page.statusTarget.innerHTML }
}

const answer = (body, status, type) => new Response(body, { status, headers: { "Content-Type": type } })

test("a signed-out page stops at the first answer and says so", async () => {
  const redirect = { type: "opaqueredirect", status: 0, ok: false, headers: new Headers() }
  for (const response of [redirect, answer("{}", 401, "application/json"), answer("", 422, "text/html"), answer("<html>", 200, "text/html")]) {
    const { polls, options, html } = await poll(response)
    assert.equal(options.redirect, "manual", "the login page must not be loaded")
    assert.equal(polls, 1)
    assert.match(html, /js\.account_pairing\.signed_out/)
  }
})

test("a server error is still reported as one", async () => {
  const { polls, html } = await poll(answer("<html>", 500, "text/html"))
  assert.equal(polls, 1)
  assert.match(html, /js\.account_pairing\.server_error/)
})

test("a pending answer keeps polling", async () => {
  const pending = { type: "basic", status: 200, ok: true, headers: new Headers({ "Content-Type": "application/json; charset=utf-8" }), json: async () => ({ paired: false }) }
  const { polls, html } = await poll(pending)
  assert.equal(polls, 3)
  assert.equal(html, "")
})
