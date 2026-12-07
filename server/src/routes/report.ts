import { Router } from 'express';
import {
  listMonthlyReports,
  readMonthlyReport,
  writeMonthlyReport,
} from '../services/vault.js';
import {
  buildMonthlySource,
  computeMonthlyHabitSummary,
  getCurrentYearMonth,
  isSafeImageFilename,
  listAvailableMonthsUpToToday,
  parseMonthlyReportMarkdown,
  parseYearMonth,
  updateMonthlyReportCover,
} from '../services/monthly-report.js';

const router = Router();

router.get('/monthly/:yearMonth', (req, res) => {
  try {
    const parsed = parseYearMonth(req.params.yearMonth);
    if (!parsed) {
      return res.status(400).json({ error: '月份格式无效，应为 YYYY-MM' });
    }

    const { year, month, yearMonth } = parsed;
    const { diaryCount, habitSummary } = computeMonthlyHabitSummary(year, month);
    const raw = readMonthlyReport(year, month);
    const availableMonths = listAvailableMonthsUpToToday();
    if (yearMonth <= getCurrentYearMonth() && !availableMonths.includes(yearMonth)) {
      availableMonths.push(yearMonth);
      availableMonths.sort((a, b) => b.localeCompare(a));
    }
    const yearlyReportMonths = listMonthlyReports(year);

    res.json({
      yearMonth,
      exists: raw !== null,
      diaryCount,
      availableMonths,
      yearlyReportMonths,
      habitSummary,
      report: raw !== null ? parseMonthlyReportMarkdown(yearMonth, raw) : null,
    });
  } catch (error) {
    res.status(500).json({ error: '月报读取失败，请重试' });
  }
});

router.get('/monthly/:yearMonth/source', (req, res) => {
  try {
    const parsed = parseYearMonth(req.params.yearMonth);
    if (!parsed) {
      return res.status(400).json({ error: '月份格式无效，应为 YYYY-MM' });
    }
    const source = buildMonthlySource(parsed.year, parsed.month);
    res.json(source);
  } catch (error) {
    res.status(500).json({ error: '月报素材读取失败，请重试' });
  }
});

router.put('/monthly/:yearMonth', (req, res) => {
  try {
    const parsed = parseYearMonth(req.params.yearMonth);
    if (!parsed) {
      return res.status(400).json({ error: '月份格式无效，应为 YYYY-MM' });
    }

    const markdown = req.body?.markdown;
    if (typeof markdown !== 'string' || !markdown.trim()) {
      return res.status(400).json({ error: '月报内容不能为空' });
    }

    const normalized = markdown.replace(/\r\n/g, '\n');
    writeMonthlyReport(parsed.year, parsed.month, normalized);
    const saved = parseMonthlyReportMarkdown(parsed.yearMonth, normalized);

    res.json({
      yearMonth: parsed.yearMonth,
      exists: true,
      report: saved,
    });
  } catch (error) {
    res.status(500).json({ error: '月报保存失败，请重试' });
  }
});

router.patch('/monthly/:yearMonth/cover', (req, res) => {
  try {
    const parsed = parseYearMonth(req.params.yearMonth);
    if (!parsed) {
      return res.status(400).json({ error: '月份格式无效，应为 YYYY-MM' });
    }

    const cover = req.body?.cover;
    if (typeof cover !== 'string' || !isSafeImageFilename(cover.trim())) {
      return res.status(400).json({ error: '封面文件名无效' });
    }

    const raw = readMonthlyReport(parsed.year, parsed.month);
    if (raw === null) {
      return res.status(404).json({ error: '该月月报尚未生成' });
    }

    const updatedMarkdown = updateMonthlyReportCover(
      parsed.yearMonth,
      raw,
      cover.trim(),
    );
    if (!updatedMarkdown) {
      return res.status(400).json({ error: '目标照片不在本月留存瞬间中' });
    }

    writeMonthlyReport(parsed.year, parsed.month, updatedMarkdown);
    res.json({
      yearMonth: parsed.yearMonth,
      report: parseMonthlyReportMarkdown(parsed.yearMonth, updatedMarkdown),
    });
  } catch (error) {
    res.status(500).json({ error: '封面更新失败，请重试' });
  }
});

export default router;
