import { describe, expect, it } from "vitest";
import { coverageFor, coverageReport, EXERCISES, SYNTHETIC_LABEL } from "../src";

const defs = Object.values(EXERCISES);

/**
 * Whole-database smoke coverage (${SYNTHETIC_LABEL}): every exercise profile
 * is replayed through the analyzer with a neutral figure in its preferred
 * view/posture. Proves no profile crashes the pipeline or produces a broken
 * report — NOT that thresholds are correct (that needs labelled data).
 */
describe(`exercise database coverage (${SYNTHETIC_LABEL})`, () => {
  const results = defs.map(coverageFor);

  it("no profile crashes the analyzer", () => {
    const crashed = results.filter((r) => r.error);
    expect(crashed.map((r) => `${r.id}: ${r.error}`)).toEqual([]);
  });

  it("every profile yields a well-formed report", () => {
    const bad = results.filter((r) => !r.error && !r.reportOk);
    expect(bad.map((r) => r.id)).toEqual([]);
  });

  it("the analyzer accepts frames for the large majority of profiles", () => {
    const s = coverageReport(defs);
    console.log(
      `coverage: ${s.analysed}/${s.total} analysed, ${s.noPerson} no-person, ${s.crashed} crashed, ${s.badReports} bad reports`,
    );
    for (const r of results.filter((r) => r.framesAnalysed === 0)) console.log(`  no frames analysed: ${r.id} (${r.view}/${r.posture})`);
    // Some postures/angles can legitimately keep the analyzer out of
    // 'analysing' on a synthetic figure; a mass rejection would mean the
    // pipeline or the generator regressed.
    expect(s.analysed).toBeGreaterThanOrEqual(Math.floor(s.total * 0.8));
    expect(s.crashed).toBe(0);
  });
});
