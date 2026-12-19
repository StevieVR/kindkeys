import { test } from "node:test";
import assert from "node:assert/strict";
import { defaultPolicy, readPolicy } from "../src/policy.ts";

test("School Time is a routine: a new child has School there, switched off", () => {
  const p = defaultPolicy();
  assert.equal(p.screenTime.schoolTime.enabled, false);
  assert.deepEqual(p.screenTime.routines.map((r) => [r.id, r.name, r.enabled, r.block.length]), [["school", "School", false, 0]]);
});

test("a School Time set up before becomes the School routine, once, on as it was", () => {
  const old = { screenTime: { schoolTime: { enabled: true, start: "09:00", end: "15:30", days: [1, 2, 3, 4, 5] },
    routines: [{ id: "r1", name: "Homework", icon: "book", enabled: true, start: "16:00", end: "18:00", days: [1, 2], block: ["game"] }] } };
  const p = readPolicy(JSON.stringify(old));
  assert.equal(p.screenTime.schoolTime.enabled, false);
  assert.deepEqual(p.screenTime.schoolTime.days, []);
  const school = p.screenTime.routines.find((r) => r.id === "school");
  assert.deepEqual(school && [school.enabled, school.start, school.end, school.days, school.block], [true, "09:00", "15:30", [1, 2, 3, 4, 5], []]);
  assert.equal(p.screenTime.routines.length, 2);
  // Deleted by the parent afterwards, it stays deleted.
  const again = readPolicy(JSON.stringify({ ...p, screenTime: { ...p.screenTime, routines: p.screenTime.routines.filter((r) => r.id !== "school") } }));
  assert.deepEqual(again.screenTime.routines.map((r) => r.id), ["r1"]);
});
