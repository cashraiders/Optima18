import { appConfig } from "../../engine/app-config.ts"
import { assembleCatalog, bills, planShift } from "../../engine/shift-planner.ts"
import { createHash } from "node:crypto"

export const config = {
  path: ["/config", "/api/v2/catalog.json", "/api/v2/status.json", "/api/v2/templates/:slug"]
}

/** Public GET requests only. No account, device identifier, event plan or persistent session. */
export default function handleCatalog(request: Request): Response {
  const headers = new Headers({
    "Content-Type": "application/json; charset=utf-8",
    "Cache-Control": "public, max-age=0, must-revalidate",
    "X-Content-Type-Options": "nosniff"
  })

  function respond(body: unknown, status = 200) {
    if (status !== 200) headers.set("Cache-Control", "no-store")
    return new Response(request.method === "HEAD" ? null : JSON.stringify(body), { status, headers })
  }

  if (request.method !== "GET" && request.method !== "HEAD") {
    headers.set("Allow", "GET, HEAD")
    return respond({ error: "Use GET or HEAD." }, 405)
  }
  const url = new URL(request.url)
  try {
    if (url.pathname === "/config") {
      headers.set("Cache-Control", "no-store")
      return respond(appConfig)
    }
    if (url.pathname === "/api/v2/status.json") {
      return respond({ service: "roomtone", version: 2, mode: "function", templates: bills.length })
    }
    if (url.pathname === "/api/v2/catalog.json") {
      const catalog = assembleCatalog()
      const digest = createHash("sha256").update(JSON.stringify(catalog)).digest("hex")
      const tag = `"roomtone-${digest}"`
      headers.set("ETag", "W/" + tag)
      const condition = request.headers.get("if-none-match")?.split(",") ?? []
      if (condition.some(item => ["*", tag, "W/" + tag].includes(item.trim()))) {
        return new Response(null, { status: 304, headers })
      }
      return respond(catalog)
    }
    const slug = url.pathname.match(/^\/api\/v2\/templates\/([a-z0-9-]{1,48})$/)?.[1]
    const bill = bills.find(item => item.id === slug)
    if (!bill) return respond({ error: "Unknown shift template." }, 404)
    const allowed = ["guests", "hours"]
    for (const key of url.searchParams.keys()) {
      if (!allowed.includes(key) || url.searchParams.getAll(key).length !== 1) {
        return respond({ error: "Use guests and hours once each." }, 400)
      }
    }
    const guests = url.searchParams.get("guests") ?? String(bill.expectedGuests)
    const hours = url.searchParams.get("hours") ?? String(bill.durationHours)
    if (!/^\d{1,4}$/.test(guests) || !/^\d{1,2}$/.test(hours)) {
      return respond({ error: "Use whole numbers for guests and hours." }, 400)
    }
    return respond(planShift({ ...bill, expectedGuests: Number(guests), durationHours: Number(hours) }))
  } catch (issue) {
    if (issue instanceof RangeError) {
      return respond({ error: "Choose 40–1200 guests and 3–10 hours." }, 422)
    }
    return respond({ error: "Could not assemble the catalog." }, 500)
  }
}
