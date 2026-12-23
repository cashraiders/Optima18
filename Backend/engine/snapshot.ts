import { writeFile, mkdir } from "node:fs/promises"
import { appConfig } from "./app-config.ts"
import { assembleCatalog } from "./shift-planner.ts"

const directory = new URL("../public/api/v2/", import.meta.url)
await mkdir(directory, { recursive: true })
await writeFile(new URL("../public/config", import.meta.url), JSON.stringify(appConfig) + "\n")
const catalog = assembleCatalog()
const status = { service: "roomtone", version: 2, mode: "snapshot", templates: catalog.templates.length }
for (const [filename, value] of [["catalog.json", catalog], ["status.json", status]] as const) {
  await writeFile(new URL(filename, directory), JSON.stringify(value, null, 2) + "\n")
}
