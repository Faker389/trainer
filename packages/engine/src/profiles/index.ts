/**
 * Loads exercise_profiles.json (the single source of profile data) through the
 * importer. Handwritten definitions still win on id collisions — see
 * exercises/index.ts.
 */
import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { dirname, resolve } from "node:path";
import { importProfiles, PROFILE_VERSION, type ImportResult } from "./import";
import { PROFILE_ID_MAP, defaultEngineId } from "./idMap";

const HERE = dirname(fileURLToPath(import.meta.url));
const JSON_PATH = resolve(HERE, "../../../../lib/assets/excercises/exercise_profiles.json");

function load(): ImportResult {
  try {
    return importProfiles(JSON.parse(readFileSync(JSON_PATH, "utf8")));
  } catch (e) {
    return {
      defs: [],
      report: { imported: [], rejected: [{ id: "<file>", reasons: [`nie można wczytać ${JSON_PATH}: ${e}`] }], warnings: [], idMap: {} },
    };
  }
}

export const profileImport: ImportResult = load();
export const importedDefs = profileImport.defs;
export const importReport = profileImport.report;
export { PROFILE_VERSION, PROFILE_ID_MAP, defaultEngineId };
export { importProfiles };
