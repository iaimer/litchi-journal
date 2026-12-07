import { Router } from 'express';
import { readDiary, DiaryNotFoundError, listDiaryMonths, listMonthDiaries } from '../services/vault.js';
import { parseDiary } from '../services/markdown.js';
import { emptyHabitData, parseHabitLines } from '../services/habit-parser.js';
import { getShanghaiDateString, parseShanghaiDate } from '../utils/date.js';

const router = Router();

router.get('/habit', async (req, res) => {
  try {
    const rawDays = queryString(req.query.days);
    const fromParam = queryString(req.query.from);
    const toParam = queryString(req.query.to);
    const stats: any[] = [];

    const today = parseShanghaiDate(getShanghaiDateString(new Date()));
    const dates: Date[] = [];
    if (fromParam !== undefined || toParam !== undefined) {
      if (fromParam === undefined || toParam === undefined) {
        res.status(400).json({ error: 'from and to are required together' });
        return;
      }

      let start: Date;
      let end: Date;
      try {
        start = parseShanghaiDate(fromParam);
        end = parseShanghaiDate(toParam);
      } catch {
        res.status(400).json({ error: 'Invalid date range' });
        return;
      }

      const rangeDays = Math.floor((end.getTime() - start.getTime()) / DAY_MS) + 1;
      if (rangeDays < 1 || rangeDays > MAX_RANGE_DAYS) {
        res.status(400).json({ error: 'Date range must contain 1 to 366 days' });
        return;
      }

      for (let i = 0; i < rangeDays; i++) {
        dates.push(new Date(start.getTime() + i * DAY_MS));
      }
    } else if (rawDays === 'all') {
      const dateKeys = new Set<string>();
      for (const month of listDiaryMonths()) {
        for (const dateKey of listMonthDiaries(month.year, month.month)) {
          if (dateKey <= getShanghaiDateString(today)) dateKeys.add(dateKey);
        }
      }
      for (const dateKey of [...dateKeys].sort()) {
        try {
          dates.push(parseShanghaiDate(dateKey));
        } catch {
          // 忽略非日记文件和不存在的日期，不影响其他有效日记。
          continue;
        }
      }
    } else {
      const requested = Number.parseInt(rawDays ?? '', 10);
      const days = Number.isFinite(requested)
        ? Math.min(Math.max(requested, 1), MAX_RANGE_DAYS)
        : 30;
      for (let i = days - 1; i >= 0; i--) {
        dates.push(new Date(today.getTime() - i * DAY_MS));
      }
    }

    for (const date of dates.slice(-MAX_RANGE_DAYS)) {
      try {
        const content = readDiary(date);
        const entry = parseDiary(content);
        const habitData = parseHabitLines(entry.sections.habits);

        stats.push({
          date: getShanghaiDateString(date),
          hasDiary: true,
          ...habitData
        });
      } catch (error) {
        if (!(error instanceof DiaryNotFoundError)) throw error;
        stats.push({
          date: getShanghaiDateString(date),
          hasDiary: false,
          ...emptyHabitData(),
        });
      }
    }

    res.json(stats);
  } catch (error) {
    res.status(500).json({ error: '习惯统计读取失败，请重试' });
  }
});

const DAY_MS = 24 * 60 * 60 * 1000;
const MAX_RANGE_DAYS = 366;

function queryString(value: unknown): string | undefined {
  return typeof value === 'string' ? value : undefined;
}


export default router;
