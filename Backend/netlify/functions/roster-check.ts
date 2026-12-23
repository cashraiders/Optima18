import { bills, reviewShift } from "../../engine/shift-planner.ts"

export const config = { path: "/api/v2/roster-check" }

const byteLimit = 1024
const keys = ["guests", "hours", "template", "version"]

async function readInput(request: Request): Promise<unknown> {
  const reader = request.body?.getReader()
  if (!reader) throw new SyntaxError()
  const buffer = new Uint8Array(byteLimit)
  let length = 0
  while (true) {
    const { done, value } = await reader.read()
    if (done) break
    if (length + value.byteLength > byteLimit) {
      await reader.cancel()
      throw new RangeError()
    }
    buffer.set(value, length)
    length += value.byteLength
  }
  return JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(buffer.subarray(0, length)))
}

/** Check a public template. A personal plan is never a valid input. */
export default async function handleReview(request: Request): Promise<Response> {
  const headers = new Headers({
    "Content-Type": "application/json; charset=utf-8",
    "Cache-Control": "no-store",
    "X-Content-Type-Options": "nosniff"
  })
  const fail = (status: number, error: string) => new Response(
    request.method === "HEAD" ? null : JSON.stringify({ error }), { status, headers }
  )
  if (request.method !== "POST") {
    headers.set("Allow", "POST")
    return fail(405, "Use POST.")
  }
  if (new URL(request.url).search) return fail(400, "Query parameters are not supported.")
  if (request.headers.get("content-type")?.split(";")[0].trim().toLowerCase() !== "application/json") {
    return fail(415, "Use application/json.")
  }
  if (Number(request.headers.get("content-length")) > byteLimit) return fail(413, "Request too large.")
  let input: unknown
  try {
    input = await readInput(request)
  } catch (issue) {
    return issue instanceof RangeError ? fail(413, "Request too large.") : fail(400, "Invalid JSON.")
  }
  if (!input || typeof input !== "object" || Object.keys(input).length !== keys.length ||
      !keys.every(key => Object.hasOwn(input, key))) {
    return fail(400, "Send version, template, guests and hours only.")
  }
  const { version, template, guests, hours } = input as Record<string, unknown>
  if (version !== 2) return fail(422, "Use version 2.")
  if (typeof template !== "string" || !/^[a-z0-9-]{1,48}$/.test(template) ||
      typeof guests !== "number" || typeof hours !== "number" ||
      !Number.isInteger(guests) || !Number.isInteger(hours)) {
    return fail(400, "Use a public slug and whole numbers.")
  }
  const bill = bills.find(candidate => candidate.id === template)
  if (!bill) return fail(404, "Unknown shift template.")
  try {
    return new Response(JSON.stringify(reviewShift({
      ...bill, expectedGuests: guests, durationHours: hours
    })), { headers })
  } catch (issue) {
    return issue instanceof RangeError
      ? fail(422, "Choose 40–1200 guests and 3–10 hours.")
      : fail(500, "Could not check the roster.")
  }
}
