import type { ExerciseDefinition } from "../core/types";
import { importedDefs } from "../profiles";
import { deadlift } from "./deadlift";
import { romanianDeadlift } from "./romanianDeadlift";
import { backSquat } from "./squat";

export { deadlift, romanianDeadlift, backSquat };

/**
 * Handwritten, verified definitions win over imported profiles on id
 * collisions (e.g. `back-squat`, `romanian-deadlift`). Imported profiles are
 * experimental: no numeric technique score until validated.
 */
const HANDWRITTEN = [deadlift, romanianDeadlift, backSquat];

export const EXERCISES: Record<string, ExerciseDefinition> = Object.fromEntries([
  ...importedDefs.filter((d) => !HANDWRITTEN.some((h) => h.id === d.id)).map((d) => [d.id, d] as const),
  ...HANDWRITTEN.map((d) => [d.id, d] as const),
]);

export function getExercise(id: string): ExerciseDefinition | undefined {
  return EXERCISES[id];
}
