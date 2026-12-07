import {
  listDiaryMonths,
  listMonthDiaries,
  listMonthlyReports,
  readDiary,
  readMonthlyReport,
  resolveImagePath,
} from './vault.js';
import { parseDiary } from './markdown.js';
import { parseHabitLines } from './habit-parser.js';
import { hasDiaryContent } from './gallery.js';
import { getShanghaiDateParts, parseShanghaiDate } from '../utils/date.js';

const YEAR_MONTH_PATTERN = /^(\d{4})-(0[1-9]|1[0-2])$/;
const DIARY_DATE_PATTERN = /^\d{4}-\d{2}-\d{2}$/;
const SAFE_IMAGE_NAME_PATTERN =
  /^[^/\\\u0000-\u001F\u007F]+\.(jpg|jpeg|png|gif|webp|heic|heif)$/i;
const IMAGE_LINK_PATTERN =
  /!\[\[([^/\\\]]+\.(?:jpg|jpeg|png|gif|webp|heic|heif))\]\]/i;
const ENTRY_ID_COMMENT_PATTERN =
  /^<!--\s*litchi-entry-id:([0-9a-f-]+)\s*-->$/i;
const PHOTO_OF_COMMENT_PATTERN =
  /^<!--\s*litchi-photo-of:([0-9a-f-]+)(?:;[^>]*)?\s*-->$/i;

const MAX_SOURCE_CHARS = 16000;
const MAX_PHOTO_CANDIDATES = 24;
const MAX_PREVIOUS_REPORTS = 3;

export interface ParsedYearMonth {
  year: number;
  month: number;
  yearMonth: string;
}

export interface MonthlyHabitStat {
  id: string;
  name: string;
  totalMinutes: number;
  deltaMinutes: number | null;
  isBuiltIn: boolean;
}

export interface MonthlyMoment {
  filename: string;
  dateLabel: string;
  title: string;
  story: string;
}

export interface MonthlyInsightSection {
  title: string;
  content: string;
  bullets: string[];
}

export interface MonthlyReportData {
  yearMonth: string;
  theme: string;
  quote: string;
  cover: string;
  moments: MonthlyMoment[];
  sections: MonthlyInsightSection[];
  updatedAt: string;
  rawMarkdown: string;
}

export interface MonthlyPhotoCandidate {
  date: string;
  filename: string;
  snippet: string;
}

export interface PreviousMonthlyReportSummary {
  yearMonth: string;
  content: string;
}

export interface MonthlyReportSource {
  yearMonth: string;
  diaryCount: number;
  habitSummary: MonthlyHabitStat[];
  entriesText: string;
  photoCandidates: MonthlyPhotoCandidate[];
  previousReports: PreviousMonthlyReportSummary[];
}

export function parseYearMonth(value: unknown): ParsedYearMonth | null {
  if (typeof value !== 'string') return null;
  const match = value.match(YEAR_MONTH_PATTERN);
  if (!match) return null;
  const year = Number(match[1]);
  if (year < 1000 || year > 9999) return null;
  const month = Number(match[2]);
  return {
    year,
    month,
    yearMonth: `${match[1]}-${match[2]}`,
  };
}

export function isSafeImageFilename(filename: string): boolean {
  return SAFE_IMAGE_NAME_PATTERN.test(filename);
}

function getTodayDateString(): string {
  const today = getShanghaiDateParts(new Date());
  return `${today.year}-${today.month.toString().padStart(2, '0')}-${today.day
    .toString()
    .padStart(2, '0')}`;
}

export function getCurrentYearMonth(): string {
  return getTodayDateString().slice(0, 7);
}

function listValidMonthDiaries(
  year: number,
  month: number,
  todayString: string,
): Array<{ dateStr: string; date: Date; content: string }> {
  const monthPrefix = `${year}-${month.toString().padStart(2, '0')}-`;
  const names = listMonthDiaries(year, month).sort((a, b) => a.localeCompare(b));
  const items: Array<{ dateStr: string; date: Date; content: string }> = [];

  for (const name of names) {
    if (!DIARY_DATE_PATTERN.test(name)) continue;
    if (!name.startsWith(monthPrefix)) continue;
    if (name > todayString) continue;
    let date: Date;
    try {
      date = parseShanghaiDate(name);
    } catch {
      continue;
    }
    try {
      const content = readDiary(date);
      items.push({ dateStr: name, date, content });
    } catch {
      continue;
    }
  }
  return items;
}

export function listAvailableMonthsUpToToday(): string[] {
  const todayString = getTodayDateString();
  const currentMonth = todayString.slice(0, 7);
  const months = listDiaryMonths()
    .map(m => `${m.year}-${m.month.toString().padStart(2, '0')}`)
    .filter(ym => ym <= currentMonth);

  // 确保当年至少包含已存在月报的月份
  const set = new Set<string>(months);
  for (const ym of listMonthlyReports()) {
    if (ym <= currentMonth) set.add(ym);
  }
  return [...set].sort((a, b) => b.localeCompare(a));
}

function aggregateMonthHabits(
  items: Array<{ content: string }>,
): {
  diaryCount: number;
  languageMinutes: number;
  readingMinutes: number;
  customDurations: Map<string, number>;
} {
  let languageMinutes = 0;
  let readingMinutes = 0;
  const customDurations = new Map<string, number>();

  for (const item of items) {
    const parsed = parseDiary(item.content);
    const habit = parseHabitLines(parsed.sections.habits);
    if (typeof habit.languageMinutes === 'number' && habit.languageMinutes > 0) {
      languageMinutes += habit.languageMinutes;
    }
    if (typeof habit.readingMinutes === 'number' && habit.readingMinutes > 0) {
      readingMinutes += habit.readingMinutes;
    }
    for (const [label, mins] of Object.entries(habit.customDurations)) {
      if (typeof mins === 'number' && mins > 0) {
        customDurations.set(label, (customDurations.get(label) ?? 0) + mins);
      }
    }
  }

  return {
    diaryCount: items.length,
    languageMinutes,
    readingMinutes,
    customDurations,
  };
}

export function computeMonthlyHabitSummary(
  year: number,
  month: number,
  todayString = getTodayDateString(),
): { diaryCount: number; habitSummary: MonthlyHabitStat[] } {
  const currentItems = listValidMonthDiaries(year, month, todayString);
  if (currentItems.length === 0) {
    return { diaryCount: 0, habitSummary: [] };
  }
  const prevYear = month === 1 ? year - 1 : year;
  const prevMonth = month === 1 ? 12 : month - 1;
  const prevItems = listValidMonthDiaries(prevYear, prevMonth, todayString);

  const cur = aggregateMonthHabits(currentItems);
  const prev = aggregateMonthHabits(prevItems);
  const hasPrevComparison = prev.diaryCount > 0;

  const stats: MonthlyHabitStat[] = [
    {
      id: 'language',
      name: '学语言',
      totalMinutes: cur.languageMinutes,
      deltaMinutes: hasPrevComparison
        ? cur.languageMinutes - prev.languageMinutes
        : null,
      isBuiltIn: true,
    },
    {
      id: 'reading',
      name: '阅读 / 共读',
      totalMinutes: cur.readingMinutes,
      deltaMinutes: hasPrevComparison
        ? cur.readingMinutes - prev.readingMinutes
        : null,
      isBuiltIn: true,
    },
  ];

  const customKeys = new Set<string>([
    ...cur.customDurations.keys(),
    ...prev.customDurations.keys(),
  ]);
  const customStats: MonthlyHabitStat[] = [];
  for (const key of customKeys) {
    const total = cur.customDurations.get(key) ?? 0;
    const prevTotal = prev.customDurations.get(key) ?? 0;
    if (total === 0 && prevTotal === 0) continue;
    customStats.push({
      id: key,
      name: key,
      totalMinutes: total,
      deltaMinutes: hasPrevComparison ? total - prevTotal : null,
      isBuiltIn: false,
    });
  }
  customStats.sort(
    (a, b) => b.totalMinutes - a.totalMinutes || a.name.localeCompare(b.name),
  );

  return {
    diaryCount: cur.diaryCount,
    habitSummary: [...stats, ...customStats],
  };
}

function cleanEntryLine(line: string): string {
  const trimmed = line.trim();
  if (!trimmed) return '';
  if (trimmed.startsWith('<!--')) return '';
  if (trimmed === '-' || /^>\s*$/.test(trimmed)) return '';
  if (trimmed.includes('- **HH:MM** 内容 #标签')) return '';
  if (trimmed.includes('总有事件值得感恩')) return '';
  return trimmed.replace(/^>\s?/, '').trim();
}

function sliceUtf16Safe(text: string, maxUnits: number): string {
  if (maxUnits <= 0 || text.length <= maxUnits) {
    return maxUnits <= 0 ? '' : text;
  }
  let end = maxUnits;
  const lastCode = text.charCodeAt(end - 1);
  if (lastCode >= 0xd800 && lastCode <= 0xdbff) {
    end -= 1;
  }
  return text.slice(0, end);
}

function cleanSnippetForCandidate(lines: string[]): string {
  const text = lines
    .map(cleanEntryLine)
    .filter(Boolean)
    .join(' ')
    .replace(/^(?:-\s*)?\*\*\d{2}:\d{2}\*\*\s*/, '')
    .replace(/\s+#[^\s#]+/g, '')
    .replace(/\s+/g, ' ')
    .trim();
  return text.length > 120 ? `${sliceUtf16Safe(text, 120)}…` : text;
}

function extractEntryMap(
  lines: string[],
  priority: number,
  out: Map<string, { priority: number; snippet: string }>,
): void {
  let buffer: string[] = [];
  for (const raw of lines) {
    const trimmed = raw.trim();
    const idMatch = trimmed.match(ENTRY_ID_COMMENT_PATTERN);
    if (idMatch) {
      const snippet = cleanSnippetForCandidate(buffer);
      if (snippet) {
        out.set(idMatch[1].toLowerCase(), { priority, snippet });
      }
      buffer = [];
      continue;
    }
    if (!trimmed) {
      buffer = [];
      continue;
    }
    if (/^(?:-\s*|>\s*)\*\*\d{2}:\d{2}\*\*/.test(trimmed)) {
      buffer = [trimmed];
    } else if (buffer.length > 0 || !trimmed.startsWith('<!--')) {
      buffer.push(trimmed);
    }
  }
}

export function buildMonthlySource(year: number, month: number): MonthlyReportSource {
  const todayString = getTodayDateString();
  const ym = `${year}-${month.toString().padStart(2, '0')}`;
  const items = listValidMonthDiaries(year, month, todayString);
  const { diaryCount, habitSummary } = computeMonthlyHabitSummary(
    year,
    month,
    todayString,
  );

  const dayTextBlocks: Array<{ dateStr: string; text: string }> = [];
  const candidatePool: Array<MonthlyPhotoCandidate & { priority: number }> = [];

  for (const item of items) {
    const parsed = parseDiary(item.content);
    if (hasDiaryContent(parsed)) {
      const parts: string[] = [];
      const addSection = (label: string, lines: string[]) => {
        const cleaned = lines.map(cleanEntryLine).filter(Boolean);
        if (cleaned.length > 0) {
          parts.push(`【${label}】\n${cleaned.join('\n')}`);
        }
      };
      addSection('小确幸', parsed.sections.happiness);
      addSection('觉察', parsed.sections.reflection);
      addSection('随手记', parsed.sections.quick_notes);
      if (parts.length > 0) {
        dayTextBlocks.push({
          dateStr: item.dateStr,
          text: `[${item.dateStr}]\n${parts.join('\n')}`,
        });
      }
    }

    // 提取带有效关联照片的候选瞬间
    const entryById = new Map<string, { priority: number; snippet: string }>();
    extractEntryMap(parsed.sections.happiness, 0, entryById);
    extractEntryMap(parsed.sections.reflection, 1, entryById);
    extractEntryMap(parsed.sections.quick_notes, 2, entryById);

    const dayFallbackSnippet =
      cleanSnippetForCandidate(parsed.sections.happiness) ||
      cleanSnippetForCandidate(parsed.sections.reflection) ||
      cleanSnippetForCandidate(parsed.sections.quick_notes);

    const seenEntryIdsForDay = new Set<string>();
    const imgLines = parsed.sections.images;
    for (let i = 0; i < imgLines.length; i++) {
      const imgMatch = imgLines[i].match(IMAGE_LINK_PATTERN);
      if (!imgMatch) continue;
      const filename = imgMatch[1];
      if (!resolveImagePath(year, filename, month)) continue;

      const nextLine = i + 1 < imgLines.length ? imgLines[i + 1].trim() : '';
      const photoOfMatch = nextLine.match(PHOTO_OF_COMMENT_PATTERN);
      if (photoOfMatch) {
        const entryId = photoOfMatch[1].toLowerCase();
        if (seenEntryIdsForDay.has(entryId)) continue;
        seenEntryIdsForDay.add(entryId);
        const linked = entryById.get(entryId);
        if (linked) {
          candidatePool.push({
            date: item.dateStr,
            filename,
            snippet: linked.snippet,
            priority: linked.priority,
          });
          continue;
        }
      }
      if (dayFallbackSnippet) {
        candidatePool.push({
          date: item.dateStr,
          filename,
          snippet: dayFallbackSnippet,
          priority: 3,
        });
      }
    }
  }

  // 均衡控制字数预算，保证整月首尾信息都完整送达 AI 且不截断 UTF-16 代理对
  let entriesText = dayTextBlocks.map(b => b.text).join('\n\n');
  if (entriesText.length > MAX_SOURCE_CHARS && dayTextBlocks.length > 0) {
    const perDayBudget = Math.max(
      120,
      Math.floor(MAX_SOURCE_CHARS / dayTextBlocks.length) - 3,
    );
    entriesText = dayTextBlocks
      .map(b =>
        b.text.length > perDayBudget
          ? `${sliceUtf16Safe(b.text, perDayBudget)}…`
          : b.text,
      )
      .join('\n\n');
  }

  candidatePool.sort(
    (a, b) => a.priority - b.priority || a.date.localeCompare(b.date),
  );
  const seenFilenames = new Set<string>();
  const photoCandidates: MonthlyPhotoCandidate[] = [];
  for (const item of candidatePool) {
    if (seenFilenames.has(item.filename)) continue;
    seenFilenames.add(item.filename);
    photoCandidates.push({
      date: item.date,
      filename: item.filename,
      snippet: item.snippet,
    });
    if (photoCandidates.length >= MAX_PHOTO_CANDIDATES) break;
  }

  // 读取目标月份之前最近最多 3 个月的已存月报
  const previousReports: PreviousMonthlyReportSummary[] = [];
  let cursorYear = year;
  let cursorMonth = month;
  for (let i = 0; i < 12 && previousReports.length < MAX_PREVIOUS_REPORTS; i++) {
    if (cursorMonth === 1) {
      cursorYear -= 1;
      cursorMonth = 12;
    } else {
      cursorMonth -= 1;
    }
    const raw = readMonthlyReport(cursorYear, cursorMonth);
    if (!raw) continue;
    const prevYm = `${cursorYear}-${cursorMonth.toString().padStart(2, '0')}`;
    const parsedPrev = parseMonthlyReportMarkdown(prevYm, raw);
    const summaryText = [
      parsedPrev.theme ? `主题：${parsedPrev.theme}` : '',
      parsedPrev.quote ? `引语：${parsedPrev.quote}` : '',
      ...parsedPrev.sections.map(s => {
        const body = [
          s.content,
          ...s.bullets.map(b => `- ${b}`),
        ]
          .filter(Boolean)
          .join('\n');
        return `### ${s.title}\n${body}`;
      }),
    ]
      .filter(Boolean)
      .join('\n\n');
    if (summaryText) {
      previousReports.unshift({ yearMonth: prevYm, content: summaryText });
    }
  }

  return {
    yearMonth: ym,
    diaryCount,
    habitSummary,
    entriesText,
    photoCandidates,
    previousReports,
  };
}

function unquoteYamlValue(raw: string): string {
  const trimmed = raw.trim();
  if (
    (trimmed.startsWith('"') && trimmed.endsWith('"')) ||
    (trimmed.startsWith("'") && trimmed.endsWith("'"))
  ) {
    const inner = trimmed.slice(1, -1);
    return trimmed.startsWith('"')
      ? inner.replace(/\\"/g, '"').replace(/\\\\/g, '\\')
      : inner.replace(/''/g, "'");
  }
  return trimmed;
}

function quoteYamlValue(value: string): string {
  const clean = value.replace(/\r?\n/g, ' ').trim();
  const escaped = clean.replace(/\\/g, '\\\\').replace(/"/g, '\\"');
  return `"${escaped}"`;
}

export function parseMonthlyReportMarkdown(
  yearMonth: string,
  markdown: string,
): MonthlyReportData {
  const lines = markdown.replace(/\r\n/g, '\n').split('\n');
  const meta: Record<string, string> = {};
  let bodyStart = 0;

  if (lines[0]?.trim() === '---') {
    const endIdx = lines.indexOf('---', 1);
    if (endIdx !== -1) {
      for (const line of lines.slice(1, endIdx)) {
        const idx = line.indexOf(':');
        if (idx === -1) continue;
        const key = line.slice(0, idx).trim();
        const val = unquoteYamlValue(line.slice(idx + 1));
        meta[key] = val;
      }
      bodyStart = endIdx + 1;
    }
  }

  const moments: MonthlyMoment[] = [];
  const sections: MonthlyInsightSection[] = [];
  let mode: 'none' | 'moments' | 'insight' = 'none';
  let currentMoment: MonthlyMoment | null = null;
  let currentSection: MonthlyInsightSection | null = null;
  let sawBlankInSection = false;

  const flushMoment = () => {
    if (currentMoment && currentMoment.filename) {
      moments.push({
        ...currentMoment,
        story: currentMoment.story.trim(),
      });
    }
    currentMoment = null;
  };

  const flushSection = () => {
    if (currentSection) {
      sections.push({
        title: currentSection.title,
        content: currentSection.content.trim(),
        bullets: currentSection.bullets,
      });
    }
    currentSection = null;
    sawBlankInSection = false;
  };

  for (let i = bodyStart; i < lines.length; i++) {
    const trimmed = lines[i].trim();

    if (trimmed.startsWith('## 📸')) {
      flushMoment();
      flushSection();
      mode = 'moments';
      continue;
    }
    if (trimmed.startsWith('## ✨')) {
      flushMoment();
      flushSection();
      mode = 'insight';
      continue;
    }
    if (trimmed.startsWith('## ')) {
      flushMoment();
      flushSection();
      mode = 'none';
      continue;
    }

    if (mode === 'moments') {
      if (trimmed.startsWith('### ')) {
        flushMoment();
        const rawHeading = trimmed.slice(4).trim();
        const parts = rawHeading.split(/\s*·\s*/);
        let dateLabel = '';
        let title = rawHeading;
        if (parts.length >= 3) {
          dateLabel = `${parts[0]} · ${parts[1]}`;
          title = parts.slice(2).join(' · ');
        } else if (parts.length === 2) {
          dateLabel = parts[0];
          title = parts[1];
        }
        currentMoment = {
          filename: '',
          dateLabel,
          title,
          story: '',
        };
        continue;
      }
      if (!currentMoment) continue;
      const imgMatch = trimmed.match(IMAGE_LINK_PATTERN);
      if (imgMatch && !currentMoment.filename) {
        currentMoment.filename = imgMatch[1];
        continue;
      }
      if (trimmed) {
        currentMoment.story = currentMoment.story
          ? `${currentMoment.story}\n${trimmed}`
          : trimmed;
      }
      continue;
    }

    if (mode === 'insight') {
      if (trimmed.startsWith('### ')) {
        flushSection();
        currentSection = {
          title: trimmed.slice(4).trim(),
          content: '',
          bullets: [],
        };
        continue;
      }
      if (!currentSection) continue;
      if (!trimmed) {
        if (currentSection.content) {
          sawBlankInSection = true;
        }
        continue;
      }
      const numberedMatch = trimmed.match(/^\d+\.\s+(.+)$/);
      if (trimmed.startsWith('- ')) {
        currentSection.bullets.push(trimmed.slice(2).trim());
        sawBlankInSection = false;
      } else if (numberedMatch) {
        currentSection.bullets.push(numberedMatch[1].trim());
        sawBlankInSection = false;
      } else {
        currentSection.content = currentSection.content
          ? `${currentSection.content}${sawBlankInSection ? '\n\n' : '\n'}${trimmed}`
          : trimmed;
        sawBlankInSection = false;
      }
    }
  }

  flushMoment();
  flushSection();

  return {
    yearMonth: meta.month || yearMonth,
    theme: meta.theme ?? '',
    quote: meta.quote ?? '',
    cover: meta.cover ?? (moments[0]?.filename ?? ''),
    moments,
    sections,
    updatedAt: meta.updatedAt ?? '',
    rawMarkdown: markdown,
  };
}

export function updateMonthlyReportCover(
  yearMonth: string,
  markdown: string,
  newCoverFilename: string,
): string | null {
  if (!isSafeImageFilename(newCoverFilename)) return null;
  const parsed = parseMonthlyReportMarkdown(yearMonth, markdown);
  const targetIdx = parsed.moments.findIndex(
    m => m.filename === newCoverFilename,
  );
  if (targetIdx === -1) return null;

  const reordered = [...parsed.moments];
  const [picked] = reordered.splice(targetIdx, 1);
  reordered.unshift(picked);

  const nowIso = new Date().toISOString();
  const lines = markdown.replace(/\r\n/g, '\n').split('\n');

  // 原地更新 frontmatter 中的 cover 与 updatedAt
  if (lines[0]?.trim() === '---') {
    const endIdx = lines.indexOf('---', 1);
    if (endIdx !== -1) {
      let replacedCover = false;
      let replacedUpdated = false;
      for (let i = 1; i < endIdx; i++) {
        if (lines[i].startsWith('cover:')) {
          lines[i] = `cover: ${quoteYamlValue(newCoverFilename)}`;
          replacedCover = true;
        } else if (lines[i].startsWith('updatedAt:')) {
          lines[i] = `updatedAt: ${quoteYamlValue(nowIso)}`;
          replacedUpdated = true;
        }
      }
      if (!replacedCover) {
        lines.splice(endIdx, 0, `cover: ${quoteYamlValue(newCoverFilename)}`);
      }
      if (!replacedUpdated) {
        const insertAt = lines.indexOf('---', 1);
        lines.splice(insertAt, 0, `updatedAt: ${quoteYamlValue(nowIso)}`);
      }
    }
  }

  // 仅重建 ## 📸 留存的瞬间 区块，保留 ## ✨ 月度洞察 正文不被意外改动
  const momentHeaderIdx = lines.findIndex(l => l.trim().startsWith('## 📸'));
  if (momentHeaderIdx !== -1) {
    let nextSectionIdx = lines.length;
    for (let i = momentHeaderIdx + 1; i < lines.length; i++) {
      if (lines[i].trim().startsWith('## ')) {
        nextSectionIdx = i;
        break;
      }
    }
    const newMomentsLines: string[] = [];
    for (const m of reordered) {
      const heading = m.dateLabel ? `${m.dateLabel} · ${m.title}` : m.title;
      newMomentsLines.push(`### ${heading}`);
      newMomentsLines.push(`![[${m.filename}]]`);
      if (m.story) newMomentsLines.push(m.story);
      newMomentsLines.push('');
    }
    lines.splice(
      momentHeaderIdx + 1,
      nextSectionIdx - (momentHeaderIdx + 1),
      ...newMomentsLines,
    );
  }

  return lines.join('\n');
}
