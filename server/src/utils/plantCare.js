import { core, coreInfo } from '../services/core.js';

export const DAY_MS = 86400000;
export const CHECKUP_DAYS = coreInfo.weekDays;
export const GROWTH_STAGES = ['seed', 'sprout', 'seedling', 'growing', 'mature', 'flowering'];
export const CARE_FIELDS = ['wateringIntervalDays', 'waterAmountMl', 'fertilizerIntervalDays', 'light', 'temperature'];

export function changedCareFields(current = {}, updates = {}) {
  return core('changedFields', { current, updates });
}

export function asDate(value) {
  if (value === null || value === undefined || value === '') return null;
  const date = new Date(value);
  return Number.isFinite(date.getTime()) ? date : null;
}

const ms = (value) => asDate(value)?.getTime() ?? null;

export function careDueAt(base, days, snoozedUntil, fallback = new Date()) {
  return new Date(core('due', { base: ms(base), days, snooze: ms(snoozedUntil), now: ms(fallback) ?? Date.now() }));
}

export function weeklyCheckupDueAt(plant, now = new Date()) {
  return new Date(core('due', {
    base: ms(plant.lastCheckupAt) ?? ms(plant.createdAt), checkup: true,
    explicit: ms(plant.nextCheckupAt), now: ms(now) ?? Date.now(),
  }));
}

export const healthStatusFor = (result) => journalSnapshot(result).healthStatus;
export const healthTrend = (previous, healthScore) => journalSnapshot({ healthScore }, previous).trend;

export function diagnosisSnapshot(result, now = new Date(), scanId) {
  return { ...core('diagnosis', result), ...(scanId ? { scanId } : {}), scannedAt: now };
}

export function journalSnapshot(result, previous = null) {
  return core('snapshot', { result, previous });
}

export function applyPlantAnalysis(plant, result, { photoUrl, now = new Date(), scanId } = {}) {
  const patch = core('apply', {
    result, now: ms(now), manual: plant.careManualFields || [],
    previous: plant.lastDiagnosis ? plant.healthScore : null,
  });
  if (!patch) return false;
  const { care, lastDiagnosis, lastCheckupAt, nextCheckupAt, ...fields } = patch;
  // Preserve mongoose tracking and the values of pinned fields.
  Object.assign(plant, fields);
  plant.care ||= {};
  Object.assign(plant.care, care);
  plant.lastDiagnosis = { ...lastDiagnosis, ...(scanId ? { scanId } : {}), scannedAt: now };
  if (photoUrl) plant.photoUrl = photoUrl;
  plant.lastCheckupAt = new Date(lastCheckupAt);
  plant.nextCheckupAt = new Date(nextCheckupAt);
  return true;
}

export const validateCare = (input) => core('validateCare', input);

export function buildWeeklyHistory(plant, entries, now = new Date()) {
  const weeks = core('weeks', {
    start: ms(plant.createdAt), now: ms(now) ?? Date.now(),
    entries: entries.map((entry) => [ms(entry.createdAt), Boolean(entry.photoUrl)]),
  });
  return weeks.map(([start, end, status, indices], index) => ({
    weekNumber: index + 1, weekStart: new Date(start), weekEnd: new Date(end),
    status, entries: indices.map((i) => entries[i]),
  }));
}
