import deck from "../public/api/v1/cue-deck.json" with { type: "json" }

const roomSizes = { rings: 210, runway: 185, islands: 160, open: 235 }
const zoneSizes = { terrace: 45, lounge: 35, secondRoom: 75, sideBar: 20 }
const menuPace = { shortList: 35, highballs: 29, zeroProof: 32, fullMenu: 21 }
const themes = {
  afterhours: { dwell: 2.8, service: 1.00 },
  listening: { dwell: 3.2, service: 0.80 },
  disco: { dwell: 2.4, service: 1.16 },
  warehouse: { dwell: 3.0, service: 0.94 },
  sunrise: { dwell: 2.5, service: 0.88 },
  showcase: { dwell: 2.0, service: 1.06 }
}
const waves = {
  rolling: { center: 0.36, width: 0.30 },
  earlyRush: { center: 0.12, width: 0.13 },
  headliner: { center: 0.47, width: 0.12 },
  lateWave: { center: 0.68, width: 0.15 }
}

interface HouseBill {
  id: string
  title: string
  theme: keyof typeof themes
  floor: keyof typeof roomSizes
  zones: (keyof typeof zoneSizes)[]
  arrival: keyof typeof waves
  bar: keyof typeof menuPace
  dj: string
  artist: string
  lighting: string
  music: string
  expectedGuests: number
  openingHour: number
  durationHours: number
}

// The roster and opening stock are outputs of the planner, never hard-coded on a bill.
export const bills: HouseBill[] = [
  {
    id: "listening", title: "Low Light Listening", theme: "listening", floor: "islands",
    zones: ["lounge"], arrival: "rolling", bar: "fullMenu", dj: "moss", artist: "echo",
    lighting: "wash", music: "ambient", expectedGuests: 115, openingHour: 19, durationHours: 4
  },
  {
    id: "disco", title: "Mirrorball Social", theme: "disco", floor: "rings",
    zones: ["terrace", "sideBar"], arrival: "earlyRush", bar: "highballs", dj: "tess", artist: "juno",
    lighting: "prism", music: "disco", expectedGuests: 245, openingHour: 21, durationHours: 5
  },
  {
    id: "warehouse", title: "North Hall Pressure", theme: "warehouse", floor: "open",
    zones: ["lounge", "secondRoom", "sideBar"], arrival: "headliner", bar: "shortList", dj: "vela",
    artist: "sable", lighting: "stripes", music: "techno", expectedGuests: 425, openingHour: 22, durationHours: 7
  },
  {
    id: "sunrise", title: "East Terrace Dawn", theme: "sunrise", floor: "runway",
    zones: ["terrace", "lounge"], arrival: "lateWave", bar: "zeroProof", dj: "orbit", artist: "mira",
    lighting: "dusk", music: "house", expectedGuests: 225, openingHour: 3, durationHours: 5
  },
  {
    id: "showcase", title: "Relay Unit Live", theme: "showcase", floor: "runway",
    zones: ["secondRoom", "sideBar"], arrival: "headliner", bar: "shortList", dj: "transit", artist: "relay",
    lighting: "prism", music: "ukGarage", expectedGuests: 315, openingHour: 20, durationHours: 5
  },
  {
    id: "afterhours", title: "After the Last Train", theme: "afterhours", floor: "rings",
    zones: ["lounge"], arrival: "rolling", bar: "zeroProof", dj: "orbit", artist: "resident",
    lighting: "amber", music: "house", expectedGuests: 350, openingHour: 23, durationHours: 8
  }
]

function boundedInteger(value: number, lower: number, upper: number): boolean {
  return Number.isInteger(value) && value >= lower && value <= upper
}

/** Guard the same limits enforced by the iOS workspace before distributing arrivals. */
function validateBill(bill: HouseBill) {
  const valid = boundedInteger(bill.expectedGuests, 40, 1200)
    && boundedInteger(bill.durationHours, 3, 10)
    && boundedInteger(bill.openingHour, 0, 23)
    && /^[a-z0-9-]{1,48}$/.test(bill.id)
    && bill.title.trim().length > 0 && bill.title.length <= 64
    && new Set(bill.zones).size === bill.zones.length
    && bill.zones.every(zone => Object.hasOwn(zoneSizes, zone))
    && Object.hasOwn(waves, bill.arrival) && Object.hasOwn(roomSizes, bill.floor)
    && Object.hasOwn(menuPace, bill.bar) && Object.hasOwn(themes, bill.theme)
    && ["house", "disco", "techno", "ambient", "ukGarage", "brokenBeat"].includes(bill.music)
    && ["orbit", "tess", "moss", "drift", "vela", "transit"].includes(bill.dj)
    && ["resident", "mira", "relay", "juno", "echo", "sable"].includes(bill.artist)
    && ["amber", "prism", "wash", "stripes", "dusk"].includes(bill.lighting)
  if (!valid) throw new RangeError("Invalid house bill")
}

/** Cumulative rounding preserves the total number of guests, including fractional peaks. */
export function quarterHourArrivals(bill: HouseBill): number[] {
  validateBill(bill)
  const { center, width } = waves[bill.arrival]
  const intervals = bill.durationHours * 4
  const weights = Array.from({ length: intervals }, (_, index) => {
    const displacement = ((index + 0.5) / intervals - center) / width
    return 0.14 + Math.exp(-0.5 * displacement ** 2)
  })
  const mass = weights.reduce((sum, value) => sum + value, 0)
  let running = 0
  let assigned = 0
  return weights.map(weight => {
    running += weight
    const target = Math.round(running / mass * bill.expectedGuests)
    const cohort = target - assigned
    assigned = target
    return cohort
  })
}

/** Size the roster to the busiest quarter-hour, with 15% bar stock in reserve.
 * Run the forecast for desired admissions before staff limits so an undersized crew
 * cannot suppress its own demand estimate. Closed-room overflow carries forward.
 */
export function reviewShift(bill: HouseBill) {
  const arrivals = quarterHourArrivals(bill)
  const capacity = bill.zones.reduce((places, zone) => places + zoneSizes[zone], roomSizes[bill.floor])
  const theme = themes[bill.theme]
  let floor = 0
  let waiting = 0
  let peakFloor = 0
  let peakOrders = 0
  let totalOrders = 0
  for (const cohort of arrivals) {
    floor -= floor / (4 * theme.dwell)
    waiting += cohort
    const admitted = Math.min(waiting, capacity - floor)
    waiting -= admitted
    floor += admitted
    const orders = (floor * 0.125 + admitted * 0.25) * theme.service
    totalOrders += orders
    peakFloor = Math.max(peakFloor, floor)
    peakOrders = Math.max(peakOrders, orders)
  }
  const pace = menuPace[bill.bar] * (bill.zones.includes("sideBar") ? 1.2 : 1)
  const template = {
    ...bill,
    doorCrew: Math.min(10, Math.ceil(Math.max(...arrivals) / 6)),
    floorCrew: Math.min(12, Math.ceil(peakFloor / 55)),
    barCrew: Math.min(12, Math.ceil(peakOrders * 4 / pace)),
    stock: Math.max(40, Math.min(3000, Math.ceil(totalOrders * 1.15 / 10) * 10))
  }
  return {
    version: 2,
    template,
    peakArrivals: Math.max(...arrivals),
    waitingAtClose: Math.ceil(waiting),
    understaffedDoor: Math.max(...arrivals) > 6 * template.doorCrew
  }
}

export function planShift(bill: HouseBill) {
  return reviewShift(bill).template
}

export function assembleCatalog() {
  const templates = bills.map(planShift)
  return { version: 2, deck, templates }
}
