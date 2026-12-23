import test from "node:test"
import assert from "node:assert/strict"
import { readFile } from "node:fs/promises"
import handleCatalog from "../netlify/functions/shift-catalog.ts"
import handleReview from "../netlify/functions/roster-check.ts"
import { assembleCatalog, bills, planShift, quarterHourArrivals } from "../engine/shift-planner.ts"

const api = "https://roomtone.test/api/v2/"
const proposal = { version: 2, template: "disco", guests: 1200, hours: 3 }

function review(input: unknown, media = "application/json", query = "") {
  return handleReview(new Request(api + "roster-check" + query, {
    method: "POST",
    headers: { "Content-Type": media },
    body: typeof input === "string" ? input : JSON.stringify(input)
  }))
}

test("conditional requests revalidate the catalog without returning bytes", async () => {
  const request = (etag = "", method = "GET") => handleCatalog(new Request(api + "catalog.json", {
    method, headers: { "If-None-Match": etag }
  }))
  const tag = request().headers.get("etag") ?? ""
  assert.match(tag, /^W\/"roomtone-[a-f0-9]{64}"$/)
  assert.equal(request("", "HEAD").headers.get("etag"), tag)
  for (const condition of [tag, "*", '"stale", ' + tag.slice(2)]) {
    const response = request(condition)
    assert.equal(response.status, 304)
    assert.equal(response.headers.get("etag"), tag)
    assert.equal(await response.text(), "")
  }
  assert.equal(request('"other"').status, 200)
})

test("every bundled preset round trips with exact staffing and stock", async () => {
  const fixture = JSON.parse(await readFile(new URL("../public/api/v2/catalog.json", import.meta.url), "utf8"))
  for (const bill of bills) {
    const response = await review({
      version: 2, template: bill.id, guests: bill.expectedGuests, hours: bill.durationHours
    })
    assert.equal(response.status, 200)
    assert.equal(response.headers.get("cache-control"), "no-store")
    assert.equal(response.headers.get("set-cookie"), null)
    const result = await response.json()
    assert.equal(result.version, 2)
    assert.deepEqual(result.template, fixture.templates.find((item: { id: string }) => item.id === bill.id))
    assert.equal(result.peakArrivals, Math.max(...quarterHourArrivals(bill)))
  }
  assert.deepEqual(fixture.templates, assembleCatalog().templates)
})

test("door and room limits surface independently of capped crew recommendations", async () => {
  const result = await (await review(proposal)).json()
  const original = bills.find(item => item.id === proposal.template)!
  assert.deepEqual(result.template, planShift({ ...original, expectedGuests: 1200, durationHours: 3 }))
  assert.ok(result.peakArrivals > 60)
  assert.equal(result.understaffedDoor, true)
  assert.ok(result.waitingAtClose > 0)
  const quiet = await (await review({ ...proposal, guests: 40, hours: 10 })).json()
  assert.equal(quiet.waitingAtClose, 0)
  assert.equal(quiet.understaffedDoor, false)
})

test("review rejects unknown fields, wrong types, ranges and oversized streams", async () => {
  for (const input of ["", "{}", "{", null, [], { ...proposal, guests: "300" },
    { ...proposal, hours: 5.2 }, { ...proposal, template: "../catalog" }, { ...proposal, user: "private" }]) {
    const response = await review(input)
    assert.equal(response.status, 400)
    assert.doesNotMatch(await response.text(), /private/)
  }
  for (const override of [{ guests: 39 }, { guests: 1201 }, { hours: 2 }, { hours: 11 }, { version: 3 }]) {
    assert.equal((await review({ ...proposal, ...override })).status, 422)
  }
  assert.equal((await review({ ...proposal, template: "unused" })).status, 404)
  assert.equal((await review(proposal, "text/plain")).status, 415)
  assert.equal((await review(proposal, "application/json", "?other=1")).status, 400)
  assert.equal((await review(" ".repeat(1025))).status, 413)
  const wrongMethod = await handleReview(new Request(api + "roster-check"))
  assert.equal(wrongMethod.status, 405)
  assert.equal(wrongMethod.headers.get("allow"), "POST")
})
