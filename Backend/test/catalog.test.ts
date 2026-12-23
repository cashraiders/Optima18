import test from "node:test"
import assert from "node:assert/strict"
import { readFile } from "node:fs/promises"
import handleCatalog, { config } from "../netlify/functions/shift-catalog.ts"
import { assembleCatalog, bills, planShift, quarterHourArrivals } from "../engine/shift-planner.ts"

function request(path: string, method = "GET") {
  return handleCatalog(new Request("https://roomtone.test/api/v2/" + path, { method }))
}

test("GET /config returns the exact Dropbox URL without redirecting or fetching it", async t => {
  const fetch = t.mock.method(globalThis, "fetch", () => assert.fail("Unexpected upstream request"))
  assert.ok(config.path.includes("/config"))
  const endpoint = "https://manager.nightclubmanagergame.com/config"
  const response = handleCatalog(new Request(endpoint))
  assert.equal(response.status, 200)
  assert.equal(response.headers.get("location"), null)
  assert.match(response.headers.get("content-type") ?? "", /^application\/json\b/)
  assert.equal(response.headers.get("cache-control"), "no-store")
  const document = await response.json()
  assert.deepEqual(document, {
    url: "https://www.dropbox.com/scl/fi/w5isk39jnpp2q0bi8agra/Optima18.json?rlkey=gebwt0wav5gbtfnp1ooz10hbo&dl=1",
    token: "Kq9mPx2w",
    encryptedEndpoint: "B0DedSuPwKQleDP/PJsmLjHRqWbQ/GDKreCoX/shyAFRwQ23kgRosM0IWJgHgDNt/FLhLrMHQ7ciPbN0rk2D3J7gRhp6OW7yPML0YQ08FBIt7LPC6Obfu0fD3qSnaAFieqJAFJDpntF8cElazSNEnLLJqwzY2vqjof+JNtmEtUUlFJ8=",
    userTrust: "https://storepal.app/nightclub-manager/privacy"
  })
  const snapshot = await readFile(new URL("../public/config", import.meta.url), "utf8")
  assert.deepEqual(JSON.parse(snapshot), document)
  assert.equal(fetch.mock.callCount(), 0)
})

test("/config supports HEAD, rejects writes and stays outside the catalog namespace", () => {
  const endpoint = "https://manager.nightclubmanagergame.com/config"
  const head = handleCatalog(new Request(endpoint, { method: "HEAD" }))
  assert.equal(head.status, 200)
  assert.equal(head.body, null)
  assert.equal(head.headers.get("cache-control"), "no-store")
  const post = handleCatalog(new Request(endpoint, { method: "POST" }))
  assert.equal(post.status, 405)
  assert.equal(post.headers.get("allow"), "GET, HEAD")
  assert.equal(request("config").status, 404)
})

test("all arrival strategies preserve guest counts for all event lengths", () => {
  for (const bill of bills) {
    for (let durationHours = 3; durationHours <= 10; durationHours++) {
      for (const expectedGuests of [40, 211, 623, 1200]) {
        const input = { ...bill, durationHours, expectedGuests }
        const intervals = quarterHourArrivals(input)
        assert.equal(intervals.length, durationHours * 4)
        assert.ok(intervals.every(count => Number.isInteger(count) && count >= 0))
        assert.equal(intervals.reduce((sum, count) => sum + count, 0), expectedGuests)
        const result = planShift(input)
        assert.ok(result.doorCrew > 0 && result.doorCrew <= 10)
        assert.ok(result.barCrew > 0 && result.barCrew <= 12)
        assert.ok(result.floorCrew > 0 && result.floorCrew <= 12)
        assert.ok(result.stock >= 40 && result.stock <= 3000)
      }
    }
  }
})

test("the public catalog and the static Drop edition have the same schema and content", async () => {
  const snapshot = JSON.parse(await readFile(new URL("../public/api/v2/catalog.json", import.meta.url), "utf8"))
  const response = request("catalog.json")
  assert.equal(response.status, 200)
  assert.match(response.headers.get("content-type") ?? "", /^application\/json/)
  assert.equal(response.headers.get("set-cookie"), null)
  assert.deepEqual(await response.json(), snapshot)
  assert.deepEqual(snapshot, assembleCatalog())
  assert.equal(new Set(snapshot.templates.map(item => item.id)).size, bills.length)
  assert.equal(snapshot.deck.cards.length, 24)
})

test("per-template GET recalculates staff and stock for the proposed crowd", async () => {
  const small = await request("templates/disco?guests=100&hours=4").json()
  const large = await request("templates/disco?guests=450&hours=4").json()
  assert.ok(large.doorCrew > small.doorCrew && large.stock > small.stock)
  assert.ok(large.floorCrew > small.floorCrew)
  assert.equal(large.expectedGuests, 450)
  assert.equal(large.durationHours, 4)
})

test("invalid slugs, parameters and unsupported methods are rejected", () => {
  assert.equal(request("templates/unknown").status, 404)
  for (const query of ["hours=x", "hours=4.5", "guests=200&guests=201", "attendees=80"]) {
    assert.equal(request("templates/disco?" + query).status, 400)
  }
  for (const query of ["hours=2", "hours=11", "guests=39", "guests=1201"]) {
    assert.equal(request("templates/disco?" + query).status, 422)
  }
  assert.equal(request("catalog.json", "POST").status, 405)
  assert.equal(request("catalog.json", "DELETE").headers.get("allow"), "GET, HEAD")
  assert.equal(request("catalog.json", "HEAD").body, null)
  assert.throws(() => planShift({ ...bills[0], zones: ["lounge", "lounge"] }), RangeError)
})

test("status distinguishes the live function from a static publish", async () => {
  assert.equal((await request("status.json").json()).mode, "function")
  const snapshot = JSON.parse(await readFile(new URL("../public/api/v2/status.json", import.meta.url), "utf8"))
  assert.equal(snapshot.mode, "snapshot")
})
