import { afterAll, beforeEach, describe, expect, it, vi } from 'vitest';
import { existsSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';

const fixture = await vi.hoisted(async () => {
  const { mkdtempSync } = await import('node:fs');
  const { tmpdir } = await import('node:os');
  const { join } = await import('node:path');
  return { root: mkdtempSync(join(tmpdir(), 'litchi-monthly-report-')) };
});

vi.mock('../config/index.js', () => ({
  default: { vaultPath: fixture.root },
}));

import reportRoutes from './report.js';
import historyRoutes from './history.js';
import habitRoutes from './habit.js';
import { getDiaryPath, getMonthlyReportPath, resolveImagePath, getAssetsDir } from '../services/vault.js';
import { parseShanghaiDate } from '../utils/date.js';

function createMockResponse() {
  return {
    statusCode: 200,
    body: undefined as any,
    status(code: number) {
      this.statusCode = code;
      return this;
    },
    json(body: unknown) {
      this.body = body;
      return this;
    },
  };
}

function getHandler(router: any, method: 'get' | 'put' | 'patch', path: string) {
  const layer = (router.stack as any[]).find(
    item => item.route?.path === path && item.route?.methods?.[method],
  );
  if (!layer) throw new Error(`Route not found: ${method.toUpperCase()} ${path}`);
  return layer.route.stack[0].handle as (req: any, res: any) => Promise<void> | void;
}

function writeTestDiary(dateStr: string, content: string) {
  const path = getDiaryPath(parseShanghaiDate(dateStr));
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, content, 'utf-8');
}

function writeTestImage(dateStr: string, filename: string) {
  const dir = getAssetsDir(parseShanghaiDate(dateStr));
  mkdirSync(dir, { recursive: true });
  writeFileSync(join(dir, filename), Buffer.from('fake-jpg-bytes'));
}

beforeEach(() => {
  rmSync(fixture.root, { recursive: true, force: true });
  mkdirSync(fixture.root, { recursive: true });
});

afterAll(() => {
  rmSync(fixture.root, { recursive: true, force: true });
});

describe('monthly report routes & service', () => {
  it('rejects invalid yearMonth formats with 400 and does not create files on empty months', async () => {
    const getReport = getHandler(reportRoutes, 'get', '/monthly/:yearMonth');

    const badRes = createMockResponse();
    await getReport({ params: { yearMonth: '2026-13' } }, badRes);
    expect(badRes.statusCode).toBe(400);

    const badYearRes = createMockResponse();
    await getReport({ params: { yearMonth: '0000-01' } }, badYearRes);
    expect(badYearRes.statusCode).toBe(400);

    const futureRes = createMockResponse();
    await getReport({ params: { yearMonth: '2099-01' } }, futureRes);
    expect(futureRes.statusCode).toBe(200);
    expect(futureRes.body.availableMonths).not.toContain('2099-01');

    const emptyRes = createMockResponse();
    await getReport({ params: { yearMonth: '2026-08' } }, emptyRes);
    expect(emptyRes.statusCode).toBe(200);
    expect(emptyRes.body.exists).toBe(false);
    expect(emptyRes.body.diaryCount).toBe(0);
    expect(emptyRes.body.habitSummary).toEqual([]);
    expect(emptyRes.body.report).toBeNull();
    expect(existsSync(getMonthlyReportPath(2026, 8))).toBe(false);
  });

  it('aggregates duration habits in pure minutes with previous-month delta and custom durations', async () => {
    // 10 月日记：学语言 148m，阅读 0m，冥想 20m
    writeTestDiary('2026-10-15', [
      '## 🏃 习惯打卡',
      '- [x] 📖 阅读/亲子共读 0 分钟',
      '- [x] 🇬🇧 学语言 100 分钟',
      '- [x] 冥想 20 分钟',
    ].join('\n'));
    writeTestDiary('2026-10-20', [
      '## 🏃 习惯打卡',
      '- [x] 🇬🇧 学语言 48 分钟',
    ].join('\n'));

    // 11 月日记：学语言 174m (+26)，阅读 7m (+7)，冥想 35m (+15)
    writeTestDiary('2026-11-01', [
      '## 🏃 习惯打卡',
      '- [ ] 📖 阅读/亲子共读 0 分钟',
      '- [x] 🇬🇧 学语言 100 分钟',
      '- [x] 冥想 35 分钟',
    ].join('\n'));
    writeTestDiary('2026-11-02', [
      '## 🏃 习惯打卡',
      '- [x] 📖 阅读/亲子共读 7 分钟',
      '- [x] 🇬🇧 学语言 74 分钟',
    ].join('\n'));

    const getReport = getHandler(reportRoutes, 'get', '/monthly/:yearMonth');
    const res = createMockResponse();
    await getReport({ params: { yearMonth: '2026-11' } }, res);

    expect(res.statusCode).toBe(200);
    expect(res.body.diaryCount).toBe(2);
    expect(res.body.habitSummary).toEqual([
      { id: 'language', name: '学语言', totalMinutes: 174, deltaMinutes: 26, isBuiltIn: true },
      { id: 'reading', name: '阅读 / 共读', totalMinutes: 7, deltaMinutes: 7, isBuiltIn: true },
      { id: '冥想', name: '冥想', totalMinutes: 35, deltaMinutes: 15, isBuiltIn: false },
    ]);
  });

  it('extracts valid photo candidates, skips missing files, and loads up to 3 previous monthly reports', async () => {
    // 准备 4 个前序月份的月报（只应返回最近 3 个：08, 09, 10，跳过 07）
    for (const [m, title] of [[7, '七月旧主题'], [8, '八月主题'], [9, '九月主题'], [10, '十月主题']] as const) {
      const mm = m.toString().padStart(2, '0');
      const reportPath = getMonthlyReportPath(2026, m);
      mkdirSync(dirname(reportPath), { recursive: true });
      writeFileSync(
        reportPath,
        `---\ntype: monthly-report\nmonth: 2026-${mm}\ntheme: ${title}\nquote: 引语${m}\n---\n\n## ✨ 月度洞察\n### 悄悄发生的变化\n内容${m}\n`,
        'utf-8',
      );
    }

    writeTestImage('2026-11-01', 'Image-20261101-001.jpg');
    writeTestDiary('2026-11-01', [
      '## 🏃 习惯打卡',
      '- [x] 🇬🇧 学语言 14 分钟',
      '',
      '## ✍️ 随手记 & 灵感',
      '- **HH:MM** 内容 #标签',
      '- **09:00** 修整了一点界面 #技术',
      '',
      '## ✨ 每日小确幸',
      '> [!success] 总有事件值得感恩🙏♥️',
      '> ',
      '> **21:32** 两个小家伙在家玩起了客厅小剧场。 #亲子',
      '<!-- litchi-entry-id:11111111-1111-4111-8111-111111111111 -->',
      '',
      '## 📸 影像记录',
      '![[Image-20261101-001.jpg]]',
      '<!-- litchi-photo-of:11111111-1111-4111-8111-111111111111;op:aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa -->',
      '![[Missing-20261101-999.jpg]]',
      '<!-- litchi-photo-of:11111111-1111-4111-8111-111111111111;op:bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb -->',
    ].join('\n'));

    const getSource = getHandler(reportRoutes, 'get', '/monthly/:yearMonth/source');
    const res = createMockResponse();
    await getSource({ params: { yearMonth: '2026-11' } }, res);

    expect(res.statusCode).toBe(200);
    expect(res.body.entriesText).toContain('客厅小剧场');
    expect(res.body.entriesText).not.toContain('**HH:MM** 内容');
    expect(res.body.photoCandidates).toEqual([
      {
        date: '2026-11-01',
        filename: 'Image-20261101-001.jpg',
        snippet: '两个小家伙在家玩起了客厅小剧场。',
      },
    ]);
    expect(res.body.previousReports.map((r: any) => r.yearMonth)).toEqual([
      '2026-08',
      '2026-09',
      '2026-10',
    ]);
  });

  it('writes monthly report atomically, swaps cover without overwriting insight text, and never pollutes history/gallery/habit routes', async () => {
    writeTestImage('2026-11-01', 'Image-20261101-001.jpg');
    writeTestImage('2026-11-29', 'Image-20261129-001.jpg');
    writeTestDiary('2026-11-01', [
      '## 🏃 习惯打卡',
      '- [x] 🇬🇧 学语言 14 分钟',
      '## ✍️ 随手记 & 灵感',
      '- **09:00** 第一条记录 #生活',
      '## 📸 影像记录',
      '![[Image-20261101-001.jpg]]',
    ].join('\n'));

    const sampleMarkdown = [
      '---',
      'type: monthly-report',
      'month: 2026-11',
      'theme: "慢慢拿回节奏"',
      'quote: "不需要每天满分，能随时接回来就是很好的节奏。"',
      'cover: "Image-20261129-001.jpg"',
      'updatedAt: "2026-12-07T00:00:00.000Z"',
      '---',
      '',
      '# 2026 年 11 月 · 月度洞察',
      '',
      '## 📸 留存的瞬间',
      '### 11 · 29 · 长广溪湿地公园',
      '![[Image-20261129-001.jpg]]',
      '暖阳下带两个孩子散步两小时。',
      '',
      '### 11 · 01 · 客厅小剧场',
      '![[Image-20261101-001.jpg]]',
      '姐弟俩拉着爸妈当观众。',
      '',
      '## ✨ 月度洞察',
      '### 悄悄发生的变化',
      '这是我在 Obsidian 里手工润色过的一段话。',
      '',
      '第二段记录了晚上十点前关机的尝试。',
      '',
      '### 下个月，可以轻轻试一试',
      '1. **把多邻国往前挪一小段**：留给睡眠。',
      '- **给晚间折腾留个收口**：到点存档。',
      '',
    ].join('\n');

    const putReport = getHandler(reportRoutes, 'put', '/monthly/:yearMonth');
    const putRes = createMockResponse();
    await putReport({ params: { yearMonth: '2026-11' }, body: { markdown: sampleMarkdown } }, putRes);
    expect(putRes.statusCode).toBe(200);
    expect(putRes.body.exists).toBe(true);
    expect(putRes.body.report.cover).toBe('Image-20261129-001.jpg');
    expect(putRes.body.report.moments).toHaveLength(2);
    expect(putRes.body.report.sections[0].content).toBe(
      '这是我在 Obsidian 里手工润色过的一段话。\n\n第二段记录了晚上十点前关机的尝试。',
    );
    expect(putRes.body.report.sections[1].bullets).toEqual([
      '**把多邻国往前挪一小段**：留给睡眠。',
      '**给晚间折腾留个收口**：到点存档。',
    ]);

    const savedPath = getMonthlyReportPath(2026, 11);
    expect(existsSync(savedPath)).toBe(true);
    expect(readFileSync(savedPath, 'utf-8')).toContain('这是我在 Obsidian 里手工润色过的一段话。');

    // PATCH cover 互换主图
    const patchCover = getHandler(reportRoutes, 'patch', '/monthly/:yearMonth/cover');
    const patchRes = createMockResponse();
    await patchCover(
      { params: { yearMonth: '2026-11' }, body: { cover: 'Image-20261101-001.jpg' } },
      patchRes,
    );
    expect(patchRes.statusCode).toBe(200);
    expect(patchRes.body.report.cover).toBe('Image-20261101-001.jpg');
    expect(patchRes.body.report.moments.map((m: any) => m.filename)).toEqual([
      'Image-20261101-001.jpg',
      'Image-20261129-001.jpg',
    ]);
    // 洞察正文完整保留
    expect(readFileSync(savedPath, 'utf-8')).toContain('这是我在 Obsidian 里手工润色过的一段话。');

    // 非法或不在瞬间里的封面拒绝更新
    const badCoverRes = createMockResponse();
    await patchCover(
      { params: { yearMonth: '2026-11' }, body: { cover: '../hack.jpg' } },
      badCoverRes,
    );
    expect(badCoverRes.statusCode).toBe(400);

    // 回归验证：YYYY-MM-月报.md 绝不污染 history 月历、画廊、habit stats
    const getMonth = getHandler(historyRoutes, 'get', '/:year/:month');
    const monthRes = createMockResponse();
    await getMonth({ params: { year: '2026', month: '11' } }, monthRes);
    expect(monthRes.statusCode).toBe(200);
    expect(monthRes.body.diaries.map((d: any) => d.date)).toEqual(['2026-11-01']);

    const getGallery = getHandler(historyRoutes, 'get', '/gallery');
    const galleryRes = createMockResponse();
    await getGallery({ query: { cursor: '2026-11', limit: '1' } }, galleryRes);
    expect(galleryRes.statusCode).toBe(200);
    expect(galleryRes.body.months[0].days.map((d: any) => d.date)).toEqual(['2026-11-01']);

    const getHabit = getHandler(habitRoutes, 'get', '/habit');
    const habitRes = createMockResponse();
    await getHabit({ query: { days: 'all' } }, habitRes);
    expect(habitRes.statusCode).toBe(200);
    expect(habitRes.body.map((d: any) => d.date)).toEqual(['2026-11-01']);
    expect(resolveImagePath(2026, 'Image-20261101-001.jpg', 11)).not.toBeNull();
  });

  it('handles empty month after active prior month, cross-year Jan->Dec lookback, out-of-month files, and 16000-char UTF-16 safe truncation', async () => {
    // 2025-12 日记与月报（跨年回溯测试）
    writeTestDiary('2025-12-20', [
      '## 🏃 习惯打卡',
      '- [x] 🇬🇧 学语言 80 分钟',
      '- [x] 冥想 30 分钟',
    ].join('\n'));
    const decReportPath = getMonthlyReportPath(2025, 12);
    mkdirSync(dirname(decReportPath), { recursive: true });
    writeFileSync(
      decReportPath,
      '---\ntype: monthly-report\nmonth: 2025-12\ntheme: 年末收尾\n---\n\n## ✨ 月度洞察\n### 悄悄发生的变化\n十二月稳住了作息。\n',
      'utf-8',
    );

    // 在 2026-01 目录放入混入的异月文件（必须被忽略）与超长含 Emoji 日记
    const janDiaryPath = getDiaryPath(parseShanghaiDate('2026-01-05'));
    mkdirSync(dirname(janDiaryPath), { recursive: true });
    writeFileSync(
      join(dirname(janDiaryPath), '2025-12-31.md'),
      '## 🏃 习惯打卡\n- [x] 🇬🇧 学语言 999 分钟\n',
      'utf-8',
    );
    for (let day = 1; day <= 10; day++) {
      const dd = day.toString().padStart(2, '0');
      const longBody = '记录美好时刻🙏'.repeat(350);
      writeTestDiary(`2026-01-${dd}`, [
        '## 🏃 习惯打卡',
        day === 1 ? '- [x] 🇬🇧 学语言 100 分钟' : '- [x] 🇬🇧 学语言 0 分钟',
        '## ✍️ 随手记 & 灵感',
        `- **09:00** ${longBody}`,
      ].join('\n'));
    }

    const getReport = getHandler(reportRoutes, 'get', '/monthly/:yearMonth');
    const janRes = createMockResponse();
    await getReport({ params: { yearMonth: '2026-01' } }, janRes);
    expect(janRes.statusCode).toBe(200);
    expect(janRes.body.diaryCount).toBe(10);
    expect(janRes.body.habitSummary.find((h: any) => h.id === 'language')).toEqual({
      id: 'language',
      name: '学语言',
      totalMinutes: 100,
      deltaMinutes: 20,
      isBuiltIn: true,
    });

    // 2026-02 空月份（哪怕 2026-01 有记录）应返回空 habitSummary
    const febRes = createMockResponse();
    await getReport({ params: { yearMonth: '2026-02' } }, febRes);
    expect(febRes.statusCode).toBe(200);
    expect(febRes.body.diaryCount).toBe(0);
    expect(febRes.body.habitSummary).toEqual([]);

    const getSource = getHandler(reportRoutes, 'get', '/monthly/:yearMonth/source');
    const sourceRes = createMockResponse();
    await getSource({ params: { yearMonth: '2026-01' } }, sourceRes);
    expect(sourceRes.statusCode).toBe(200);
    expect(sourceRes.body.previousReports.map((r: any) => r.yearMonth)).toEqual(['2025-12']);
    expect(sourceRes.body.entriesText.length).toBeLessThanOrEqual(16000);
    expect(sourceRes.body.entriesText).toContain('[2026-01-01]');
    expect(sourceRes.body.entriesText).toContain('[2026-01-10]');
    // 确认无孤立 UTF-16 代理字符
    expect(Buffer.from(sourceRes.body.entriesText, 'utf8').toString('utf8')).toBe(
      sourceRes.body.entriesText,
    );
  });
});
