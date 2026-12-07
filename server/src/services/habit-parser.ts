import {
  isBuiltInHabitLine,
  isCheckedLine,
  isLanguageLine,
  isReadingLine,
  isStepsLine,
  isSupplementLine,
  isWaterLine,
} from './habit-identity.js';

export interface ParsedHabitData {
  water: number;
  steps: number;
  reading: boolean;
  language: boolean;
  supplements: boolean;
  readingMinutes: number | null;
  languageMinutes: number | null;
  customCheckboxes: Record<string, boolean>;
  customDurations: Record<string, number>;
}

export function emptyHabitData(): ParsedHabitData {
  return {
    water: 0,
    steps: 0,
    reading: false,
    language: false,
    supplements: false,
    readingMinutes: null,
    languageMinutes: null,
    customCheckboxes: {},
    customDurations: {},
  };
}

export function parseHabitLines(lines: readonly string[]): ParsedHabitData {
  const data = emptyHabitData();

  for (const line of lines) {
    if (isWaterLine(line)) {
      const match = line.match(/饮水\s+(\d+)\s*mL/);
      if (match) data.water = parseInt(match[1], 10);
    }

    if (isStepsLine(line)) {
      const match = line.match(/(\d+)\s*步/);
      if (match) data.steps = parseInt(match[1], 10);
    }

    if (isReadingLine(line)) {
      data.reading = isCheckedLine(line);
      const match = line.match(/(\d+)\s*(?:分钟|min)\s*$/i);
      if (match) data.readingMinutes = parseInt(match[1], 10);
    }

    if (isLanguageLine(line)) {
      data.language = isCheckedLine(line);
      const match = line.match(/(\d+)\s*(?:分钟|min)\s*$/i);
      if (match) data.languageMinutes = parseInt(match[1], 10);
    }

    if (isSupplementLine(line)) {
      data.supplements = isCheckedLine(line);
    }

    const durationMatch = line.match(/^(?:\s*)-\s*(?:\[[ xX]\]\s*)?(.+?)\s+(\d+)\s*(?:分钟|min)\s*$/i);
    if (durationMatch && !isBuiltInHabitLine(line)) {
      data.customDurations[durationMatch[1].trim()] = parseInt(durationMatch[2], 10);
      continue;
    }

    const checkboxMatch = line.match(/^\s*-\s*\[([ xX])\]\s*(.+?)\s*$/);
    if (checkboxMatch && !isBuiltInHabitLine(line)) {
      data.customCheckboxes[checkboxMatch[2].trim()] =
        checkboxMatch[1].toLowerCase() === 'x';
    }
  }

  return data;
}
