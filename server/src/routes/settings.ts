import { randomUUID } from 'node:crypto';
import { writeAtomicFile } from '../services/atomic-file.js';
import { Router } from 'express';
import { closeSync, fsyncSync, openSync, existsSync, readFileSync, writeFileSync, mkdirSync } from 'fs';
import { join, dirname } from 'path';
import config from '../config/index.js';

const router = Router();

const TAG_FILE = join(config.vaultPath, '.litchi-journal', 'tag-system.json');
const TEMPLATE_DIR = join(config.vaultPath, '_Templates');
const TEMPLATE_FILE = join(TEMPLATE_DIR, '标签规范.md');
const GENERATED_START = '<!-- litchi-journal-tag-config:start -->';
const GENERATED_END = '<!-- litchi-journal-tag-config:end -->';

const DEFAULT_TAG_CONFIG = {
  domains: [
    { id: 'parenting', name: '亲子', description: '共同经历、照护、教育与成长记录', order: 0, topics: [
      { id: 'parenting-play', name: '陪伴日常', description: '一起活动、游戏、出行和日常共处', order: 0 },
      { id: 'parenting-growth', name: '成长观察', description: '阶段变化、语言表达、新技能与身体照护记录', order: 1 },
      { id: 'parenting-explore', name: '自主探索', description: '自信、独立和主动尝试', order: 2 },
      { id: 'parenting-guide', name: '情绪引导', description: '情绪安抚、沟通商量、规则与教育引导', order: 3 },
    ]},
    { id: 'work', name: '工作', description: '职业任务和职场活动', order: 1, topics: [
      { id: 'work-task', name: '任务执行', description: '具体工作任务与日常推进', order: 0 },
      { id: 'work-problem', name: '问题解决', description: '工作中遇到的异常、难点和排查处理', order: 1 },
      { id: 'work-efficiency', name: '效率管理', description: '工作节奏、流程优化与效率提升', order: 2 },
    ]},
    { id: 'tech', name: '技术', description: '开发、调试与工具工作流实践', order: 2, topics: [
      { id: 'tech-impl', name: '开发实现', description: '编码、功能开发与脚本制作', order: 0 },
      { id: 'tech-debug', name: '排错调试', description: '报错排查、环境排错与调试', order: 1 },
      { id: 'tech-tools', name: '工具折腾', description: '软件、插件、AI 工具与工作流折腾', order: 2 },
    ]},
    { id: 'study', name: '学习', description: '知识学习、阅读笔记与语言练习', order: 3, topics: [
      { id: 'study-knowledge', name: '知识学习', description: '课程、视频、播客或系统性知识学习', order: 0 },
      { id: 'study-reading', name: '阅读笔记', description: '读书、文章阅读及随感摘录笔记', order: 1 },
      { id: 'study-language', name: '语言学习', description: '外语练习、口语与词汇积累', order: 2 },
    ]},
    { id: 'life', name: '生活', description: '个人生活日常', order: 4, topics: [
      { id: 'life-daily', name: '日常记录', description: '没有明确场景的日常琐事与随记', order: 0 },
      { id: 'life-consume', name: '消费种草', description: '商品种草、对比、购买与使用体验', order: 1 },
      { id: 'life-feeling', name: '情绪感受', description: '个人心情、状态与情绪记录', order: 2 },
      { id: 'life-interest', name: '兴趣娱乐', description: '游戏、音乐、爱好与休闲放松', order: 3 },
    ]},
  ],
  methods: [
    { id: 'reflect', name: '反思', description: '对自身行为和思考的回顾', order: 0 },
    { id: 'methodology', name: '方法论', description: '系统化的方法和流程', order: 1 },
    { id: 'problem-analysis', name: '问题分析', description: '分析问题原因和解决方案', order: 2 },
    { id: 'remember', name: '回忆', description: '对过去经历的回忆', order: 3 },
  ],
};

function ensureDir(path: string) {
  const dir = dirname(path);
  if (!existsSync(dir)) mkdirSync(dir, { recursive: true });
}

function loadTagConfig(): unknown {
  if (!existsSync(TAG_FILE)) return null;
  const raw = readFileSync(TAG_FILE, 'utf-8');
  try {
    const parsed = JSON.parse(raw);
    return validateConfig(parsed) ? null : parsed;
  } catch { return null; }
}

function generateTemplate(config: {
  domains: Array<{ name: string; description?: string; topics: Array<{ name: string; description?: string }> }>;
  methods: Array<{ name: string; description?: string }>;
}): string {
  const lines: string[] = [
    GENERATED_START,
    '## 当前标签配置',
    '',
    '由 Litchi Journal 标签管理系统自动生成。此区块之外的人工规范会被保留。',
    '',
    '输出必须包含：润色正文 + 1个领域标签 + 1个对应主题标签 + 0-1个方法标签。',
    '',
    '### 领域与主题',
    '',
  ];

  for (const domain of config.domains) {
    lines.push(`- **#${domain.name}**${domain.description ? `：${domain.description}` : ''}`);
    for (const topic of domain.topics) {
      lines.push(`  - #${topic.name}${topic.description ? `：${topic.description}` : ''}`);
    }
    lines.push('');
  }

  lines.push('### 方法');
  lines.push('');
  for (const method of config.methods) {
    lines.push(`- **#${method.name}**${method.description ? `：${method.description}` : ''}`);
  }
  lines.push('');

  lines.push('## 判定顺序');
  lines.push('');
  lines.push('1. 先判断记录所属的人生场景，再选择主题。动作词不能反过来决定领域。');
  lines.push('2. 只从当前标签表中选择，不创建新标签。');
  lines.push('3. 领域优先看人生场景，主题必须从所选领域下面选择。');
  lines.push('4. 如果多个领域都可能成立，优先选择最能解释记录重要性的场景。');
  lines.push('5. 方法标签只在内容明显包含对应处理方式时添加。');
  lines.push('6. 缺少明确场景证据时，选择说明最接近日常、生活或兜底含义的领域和主题。');
  lines.push('');
  lines.push(GENERATED_END);

  return lines.join('\n');
}

function updateTemplateFile(generated: string) {
  ensureDir(TEMPLATE_FILE);
  if (!existsSync(TEMPLATE_FILE)) {
    writeAtomicFile(TEMPLATE_FILE, `# 标签规范\n\n${generated}\n`);
    return;
  }

  const existing = readFileSync(TEMPLATE_FILE, 'utf-8');
  const start = existing.indexOf(GENERATED_START);
  const end = existing.indexOf(GENERATED_END);
  if (start >= 0 && end > start) {
    const before = existing.slice(0, start).trimEnd();
    const after = existing.slice(end + GENERATED_END.length).trimStart();
    writeAtomicFile(TEMPLATE_FILE, `${before}\n\n${generated}\n\n${after}`.trimEnd() + '\n');
    return;
  }

  writeAtomicFile(TEMPLATE_FILE, `${existing.trimEnd()}\n\n${generated}\n`);
}

function validateConfig(config: { domains: unknown; methods: unknown }): string | null {
  if (!config || typeof config !== 'object') return '标签配置必须是对象';
  if (!Array.isArray(config.domains)) return 'domains 必须是数组';
  if (!Array.isArray(config.methods)) return 'methods 必须是数组';
  if (config.domains.length === 0) return '至少保留 1 个领域';
  if (config.domains.reduce((s: number, d: { topics?: unknown }) => s + (Array.isArray(d?.topics) ? d.topics.length : 0), 0) === 0) {
    return '至少保留 1 个主题';
  }

  const seen = new Set<string>();
  const validateName = (name: unknown, label: string): string | null => {
    if (!name || typeof name !== 'string' || !name.trim()) return `${label}名称为空`;
    const normalized = name.trim();
    if (normalized.startsWith('#')) return `${label}「${normalized}」不能以 # 开头`;
    if (seen.has(normalized)) return `标签「${normalized}」重复`;
    seen.add(normalized);
    return null;
  };

  for (const domain of config.domains) {
    if (!domain || typeof domain !== 'object') return '领域格式无效';
    const domainNameError = validateName(domain.name, '领域');
    if (domainNameError) return domainNameError;
    if (!Array.isArray(domain.topics)) return `领域 ${domain.name} 的 topics 不是数组`;
    if (domain.topics.length === 0) return `领域 ${domain.name} 至少保留 1 个主题`;
    for (const topic of domain.topics) {
      if (!topic || typeof topic !== 'object') return '主题格式无效';
      const topicNameError = validateName(topic.name, '主题');
      if (topicNameError) return topicNameError;
    }
  }
  for (const method of config.methods) {
    if (!method || typeof method !== 'object') return '方法格式无效';
    const methodNameError = validateName(method.name, '方法');
    if (methodNameError) return methodNameError;
  }
  return null;
}

router.get('/tags', async (_req, res) => {
  try {
    const existing = loadTagConfig();
    if (existing) return res.json(existing);
    res.json(DEFAULT_TAG_CONFIG);
  } catch (error) {
    res.status(500).json({ error: '标签配置操作失败，请重试' });
  }
});

router.put('/tags', async (req, res) => {
  try {
    const config = req.body;
    const validationError = validateConfig(config);
    if (validationError) return res.status(400).json({ error: validationError });

    ensureDir(TAG_FILE);
    if (existsSync(TAG_FILE) && loadTagConfig() == null) {
      const raw = readFileSync(TAG_FILE);
      const backup = openSync(`${TAG_FILE}.corrupt-${Date.now()}-${randomUUID()}`, 'wx', 0o600);
      try {
        writeFileSync(backup, raw);
        fsyncSync(backup);
      } finally { closeSync(backup); }
    }
    writeAtomicFile(TAG_FILE, JSON.stringify(config, null, 2));

    try {
      updateTemplateFile(generateTemplate(config));
    } catch {
      return res.json({ success: true, warnings: ['TAG_TEMPLATE_SYNC_FAILED'] });
    }

    res.json({ success: true });
  } catch (error) {
    res.status(500).json({ error: '标签配置操作失败，请重试' });
  }
});

export default router;
