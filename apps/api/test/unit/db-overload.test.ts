import { expect, test } from "bun:test"
import { query } from "../../src/db"

const databaseFailing = (failures: number, message: string) => {
  let reads = 0
  const all = async () => {
    if (++reads <= failures) throw new Error(message)
    return { results: [{ id: 1 }] }
  }
  return { database: { prepare: () => ({ bind: () => ({ all }) }) } as any, reads: () => reads }
}

test("a read D1 refuses as overloaded is tried again, any other failure isn't", async () => {
  const overloaded = databaseFailing(1, "D1_ERROR: D1 DB is overloaded. Too many resources consumed within a 10 second window.")
  expect((await query("SELECT 1", [], overloaded.database)).rows).toEqual([{ id: 1 }])
  expect(overloaded.reads()).toBe(2)

  const broken = databaseFailing(1, "D1_ERROR: no such table")
  await expect(query("SELECT 1", [], broken.database)).rejects.toThrow("no such table")
  expect(broken.reads()).toBe(1)
})
