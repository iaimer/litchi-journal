import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../models/ai_config.dart';
import '../models/monthly_report.dart';
import '../models/polish_result.dart';
import '../models/tag_config.dart';
import '../models/tag_settings.dart';
import '../widgets/entry_type.dart';
import 'monthly_report_parser.dart';
import 'polish_result_parser.dart';

class PolisherService {
  static const requestTimeout = Duration(seconds: 30);
  static const monthlyRequestTimeout = Duration(seconds: 90);

  static const defaultPolishPrompt = '''
你是一个日记润色助手。请将用户输入的内容进行润色。

【润色规则】
1. 使用自然、温和、清晰的中文润色用户原文。
2. 保留用户原意，不要改变事实。
3. 不要编造用户没有说过的内容。
4. 不要过度文学化，不要写成鸡汤。
5. 保持适合日记回看的表达。
6. 输出润色后的正文即可。''';

  static const defaultCoachPrompt = '''
你是一位理性、克制的日记回顾者。基于当天日记内容，输出 250-300 字的分析。使用第二人称“你”。

按以下结构输出，模块间空行分隔：

📌 模式识别
今天的行为模式或思维惯性

⚠️ 矛盾指出
温和指出言行不一致的地方

🎯 行动建议
明天可做的具体小改进

💬 暖心鼓励
注入一点情绪价值，给继续记录、持续改进的勇气

铁律：
- 总字数严格 250-300 字，不超出、不偷懒
- 只基于原文，不编造
- 只分析输入中实际出现的已填写内容；没有出现的模块视为未填写，完全忽略
- 不要因为某个模块没填，就围绕这个缺失模块提出分析、提醒或行动建议
- 如果焦虑时刻没有真实回答，不要提焦虑记录、焦虑处理或补填焦虑
- 必须输出 🎯 行动建议，内容用于保存为「明日寄语」，不能省略
- 回顾口吻，客观直接，不说教''';

  static const defaultMonthlyInsightPrompt = '''
你是一位温柔、克制的个人月度观察者。请基于用户本月的日记内容（以及可能附带的最近几个月已存月报），用第二人称“你”写一份约 500–600 字的月度洞察。

【气质与边界】
1. 温柔地克制：平视、真诚、不居高临下；不要审视挑刺、不要设“矛盾指出”、不要点名批评断更或时长少、不要打鸡血或喊空洞口号。
2. 概括但不隐藏具体事件：自然融入本月真实发生的具体事件与细节，但不要使用生硬的具体日期括号（例如不要写“11/1”“11/30”），避免流水账。
3. 跨月对照：若输入提供了前几个月的月报，柔和地看见脉络延续与细微松动，绝不把上月建议当成未完成的追责或退步打分；若无前序月报，则对比本月前半段与后半段的变化。
4. 严禁编造原文未出现的事件、情绪或照片。

【输出结构（严格按以下标记输出）】
[主题]
6–10 字的本月核心短题（如：慢慢拿回节奏）

[引语]
1 句 15–25 字、最能代表本月心境的温润短句

[留存瞬间]
从输入提供的“当月带图候选”中，按记忆分量从高到低挑选最多 3 个最值得留存的瞬间（第 1 个将默认作为主封面）。每行严格按格式输出：
照片文件名 | MM · DD | 4–8字短标题 | 20–40字温润一句记忆
（若当月无带图候选，此段留空；严禁自造文件名）

[悄悄发生的变化]
分 2–3 个短自然段（段间空一行，合计约 140–160 字），聚焦本月心境、行动或节奏的真实转向。

[反复出现的模式]
分 2–3 个短自然段（段间空一行，合计约 140–160 字），平视地看见反复出现的行为习惯与情绪反应，同时看见它的正面价值。

[正在起作用的支点]
分 2 个短自然段（段间空一行，合计约 90–110 字），点出已经在稳稳托住你的习惯、边界或关系。

[下个月，可以轻轻试一试]
2–3 条极轻、低门槛的小建议，用“1. **短标题**：说明”数字序号格式，无压迫感。''';

  static const _coachGuardrails = '''
【生成边界】
1. 只从输入中已经填写的模块内容提取模式、矛盾、行动和鼓励。
2. 输入中没有出现的模块表示用户没有填写；不要评价、提醒或建议用户补填该模块。
3. 如果没有真实焦虑回答，不得围绕焦虑模块生成分析或明日行动。
4. 必须输出「🎯 行动建议」模块，1-2 条即可，用作明日寄语保存。''';

  static const _retryInstruction = '''
【重要提醒】
你上一次没有输出合法标签。这次必须严格要求：

1. 在最后一行输出标签，格式为：#领域 #主题 [#可选方法]
2. 必须输出 1 个领域 + 1 个主题
3. 可选 1 个方法
4. 标签必须来自上面列出的可选标签，不允许创造新标签
5. 不要输出解释，只输出正文和标签
6. 方法名（如 #反思）不能替代领域或主题，必须同时输出领域+主题

输出示例：
润色后的正文内容
#亲子 #情绪引导 #反思''';

  final http.Client _http;

  PolisherService({http.Client? httpClient})
    : _http = httpClient ?? http.Client();

  Future<AIConnectionResult> testConnection({required AIConfig config}) async {
    final baseUrl = config.baseUrl.trim();
    final uri = Uri.tryParse(baseUrl);
    if (baseUrl.isEmpty ||
        uri == null ||
        uri.host.isEmpty ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      return const AIConnectionResult.failure('请输入有效的 Base URL');
    }
    if (config.apiKey.trim().isEmpty) {
      return const AIConnectionResult.failure('请输入 API Key');
    }
    if (config.model.trim().isEmpty) {
      return const AIConnectionResult.failure('请输入 Model');
    }

    try {
      await _callAI(
        config: config,
        systemPrompt: '你是连接测试助手，只回复 OK。',
        userContent: '请回复 OK。',
        maxTokens: 16,
      );
      return const AIConnectionResult.success();
    } catch (error) {
      return AIConnectionResult.failure(_connectionErrorMessage(error));
    }
  }

  static String _connectionErrorMessage(Object error) {
    if (error is AIProviderException) {
      return '连接失败：${error.message}';
    }
    if (error is AIRequestException) {
      return switch (error.statusCode) {
        401 || 403 => '连接失败：API Key 无效或没有访问权限',
        404 => '连接失败：接口地址或 Model 不存在',
        429 => '连接失败：已达到限流或使用额度上限',
        >= 500 => '连接失败：AI 服务暂时不可用，请稍后重试',
        _ => '连接失败：服务返回错误 (${error.statusCode})',
      };
    }

    final message = error.toString();
    if (message.contains('AI 请求超时')) {
      return '连接失败：请求超时，请检查网络或服务状态';
    }
    if (message.contains('无法连接到 AI 服务')) {
      return '连接失败：无法访问服务地址，请检查网络';
    }
    if (message.contains('AI 网络请求失败')) {
      return '连接失败：服务中断了网络连接，请重试或切换 Model';
    }
    return '连接失败：请检查 API Key、Model 或服务地址';
  }

  static String readableError(Object error) {
    if (error is AIProviderException) {
      return _isNetworkMessage(error.message)
          ? '暂时无法润色，请检查网络后重试'
          : '润色服务暂不可用，请稍后重试';
    }
    if (error is AIRequestException) {
      return switch (error.statusCode) {
        401 || 403 || 404 => '润色服务暂不可用，请前往设置检查配置',
        429 => '润色请求较多，请稍后重试',
        _ => '润色服务暂不可用，请稍后重试',
      };
    }

    final message = error.toString().replaceFirst('Exception: ', '');
    if (message.contains('内容为空')) return '请先写下内容';
    if (message.contains('润色未启用') ||
        message.contains('尚未配置') ||
        message.contains('未配置') ||
        message.contains('配置不完整') ||
        message.contains('启用并配置')) {
      return '润色功能尚未配置，请前往设置';
    }
    if (message.contains('请求超时')) {
      return '润色超时，请稍后重试';
    }
    if (_isNetworkMessage(message)) {
      return '暂时无法润色，请检查网络后重试';
    }
    return '润色服务暂不可用，请稍后重试';
  }

  static String readableCoachError(Object error) {
    if (error is AIRequestException &&
        (error.statusCode == 401 ||
            error.statusCode == 403 ||
            error.statusCode == 404)) {
      return '今日回顾尚未配置，请前往设置';
    }

    if (error is AIProviderException || error is AIRequestException) {
      return '暂时无法生成回顾，请稍后重试';
    }

    final message = error.toString().replaceFirst('Exception: ', '');
    if (message.contains('尚未配置') ||
        message.contains('未启用') ||
        message.contains('配置')) {
      return '今日回顾尚未配置，请前往设置';
    }
    if (message.contains('保存人生教练') ||
        message.contains('保存今日回顾') ||
        message.contains('保存明日寄语')) {
      return '今日回顾保存失败，请重试';
    }
    return '暂时无法生成回顾，请稍后重试';
  }

  static String readableMonthlyError(Object error) {
    if (error is AIRequestException &&
        (error.statusCode == 401 ||
            error.statusCode == 403 ||
            error.statusCode == 404)) {
      return '月度洞察尚未配置或密钥无效，请前往设置检查';
    }
    if (error is AIProviderException || error is AIRequestException) {
      return '暂时无法生成月度洞察，请稍后重试';
    }
    final message = error.toString().replaceFirst('Exception: ', '');
    if (message.contains('尚未配置') ||
        message.contains('未启用') ||
        message.contains('配置')) {
      return '月度洞察尚未配置，请前往设置';
    }
    if (message.contains('没有日记内容')) {
      return '本月尚无日记内容，写几篇再生成吧';
    }
    if (message.contains('超时')) {
      return '生成月度洞察超时，请稍后重试';
    }
    if (_isNetworkMessage(message)) {
      return '无法连接 AI 服务，请检查网络后重试';
    }
    return '暂时无法生成月度洞察，请稍后重试';
  }

  static bool _isNetworkMessage(String message) {
    return message.contains('无法连接') ||
        message.contains('网络请求失败') ||
        message.contains('中断了连接');
  }

  Future<PolishResult> polish({
    required String content,
    required EntryType entryType,
    required TagConfig tagConfig,
    required AIConfig config,
    TagSettings? tagSettings,
  }) async {
    if (!config.isUsable) {
      throw Exception('AI 润色未启用或配置不完整');
    }
    if (content.trim().isEmpty) {
      throw Exception('内容为空');
    }

    final systemPrompt = _buildSystemPrompt(
      entryType: entryType,
      tagConfig: tagConfig,
      customPrompt: config.polishPrompt,
    );

    // First attempt
    var rawContent = await _callAI(
      config: config,
      systemPrompt: systemPrompt,
      userContent: content,
    );
    var result = const PolishResultParser().parse(
      rawContent,
      tagConfig,
      tagSettings: tagSettings,
    );

    if (result.tags.isNotEmpty) return result;

    // Retry with stronger tag instruction
    final retryPrompt = '$systemPrompt\n\n$_retryInstruction';
    rawContent = await _callAI(
      config: config,
      systemPrompt: retryPrompt,
      userContent: content,
    );
    result = const PolishResultParser().parse(
      rawContent,
      tagConfig,
      tagSettings: tagSettings,
    );

    return result;
  }

  Future<String> _callAI({
    required AIConfig config,
    required String systemPrompt,
    required String userContent,
    int maxTokens = 512,
    String userPrefix = '原文：',
    Duration? timeout,
  }) async {
    final chatUrl = PolisherService.chatUrl(config.baseUrl);
    final requestBody = <String, dynamic>{
      'model': config.model.isNotEmpty ? config.model : config.resolvedModel,
      'messages': [
        {'role': 'system', 'content': systemPrompt},
        {'role': 'user', 'content': '$userPrefix$userContent'},
      ],
      'max_tokens': maxTokens,
    };
    if (_usesOfficialDeepSeekApi(config.baseUrl)) {
      requestBody['thinking'] = {'type': 'disabled'};
    }
    if (_usesBeijingBailianFlash(chatUrl, config.model)) {
      requestBody['enable_thinking'] = false;
    }
    late final http.Response response;
    try {
      response = await _callWithTimeout(
        () => _http.post(
          Uri.parse(chatUrl),
          headers: {
            'Authorization': 'Bearer ${config.apiKey}',
            'Content-Type': 'application/json',
          },
          body: jsonEncode(requestBody),
        ),
        timeout: timeout ?? requestTimeout,
      );
    } catch (error) {
      if (_usesOpenCodeGoEndpoint(config.baseUrl) &&
          error.toString().contains('AI 网络请求失败')) {
        throw const AIProviderException('OpenCode Go 上游中断了连接，请稍后重试');
      }
      rethrow;
    }

    if (response.statusCode != 200) {
      throw AIRequestException(response.statusCode);
    }

    final json = jsonDecode(response.body) as Map<String, dynamic>;
    final choices = json['choices'] as List?;
    if (choices == null || choices.isEmpty) {
      throw Exception('AI 未返回结果');
    }

    final message =
        (choices[0] as Map<String, dynamic>)['message']
            as Map<String, dynamic>?;
    final rawContent = message?['content'] as String?;
    if (rawContent == null || rawContent.trim().isEmpty) {
      throw Exception('AI 结果为空');
    }

    return rawContent.trim();
  }

  Future<http.Response> _callWithTimeout(
    Future<http.Response> Function() request, {
    Duration timeout = requestTimeout,
  }) async {
    try {
      return await request().timeout(timeout);
    } on TimeoutException {
      throw Exception('AI 请求超时，请稍后重试');
    } on SocketException {
      throw Exception('无法连接到 AI 服务，请检查网络或服务地址');
    } on http.ClientException {
      throw Exception('AI 网络请求失败，请检查服务地址');
    }
  }

  /// 基于整月日记、习惯时长、带图候选与前序月报生成结构化月度洞察。
  Future<MonthlyReportData> generateMonthlyInsight({
    required AIConfig config,
    required MonthlyReportSource source,
  }) async {
    if (!config.isUsable) {
      throw Exception('月度洞察尚未配置，请前往设置');
    }
    if (source.entriesText.trim().isEmpty && source.photoCandidates.isEmpty) {
      throw Exception('本月没有日记内容');
    }

    final trimmed = config.monthlyInsightPrompt?.trim();
    final systemPrompt = (trimmed != null && trimmed.isNotEmpty)
        ? trimmed
        : defaultMonthlyInsightPrompt;

    final userBuffer = StringBuffer();
    userBuffer.writeln('目标月份：${source.yearMonth}（有效日记 ${source.diaryCount} 篇）');
    userBuffer.writeln();

    if (source.habitSummary.isNotEmpty) {
      userBuffer.writeln('【本月习惯累计时长】');
      for (final h in source.habitSummary) {
        final delta = h.deltaMinutes == null
            ? ''
            : h.deltaMinutes! >= 0
                ? '（较上月 +${h.deltaMinutes} 分钟）'
                : '（较上月 ${h.deltaMinutes} 分钟）';
        userBuffer.writeln('- ${h.name}：${h.totalMinutes} 分钟$delta');
      }
      userBuffer.writeln();
    }

    if (source.previousReports.isNotEmpty) {
      userBuffer.writeln('【前几个月已存月报（仅供温和对照变化，不可用作未完成追责）】');
      for (final prev in source.previousReports) {
        userBuffer.writeln('--- ${prev.yearMonth} ---');
        userBuffer.writeln(prev.content);
        userBuffer.writeln();
      }
    }

    if (source.photoCandidates.isNotEmpty) {
      userBuffer.writeln('【当月带图候选（只可从以下文件名中挑选最多 3 个，严禁自造文件名）】');
      for (final c in source.photoCandidates) {
        userBuffer.writeln('${c.filename} | ${c.date} | ${c.snippet}');
      }
      userBuffer.writeln();
    } else {
      userBuffer.writeln('【当月带图候选】无');
      userBuffer.writeln();
    }

    userBuffer.writeln('【本月日记内容】');
    userBuffer.writeln(source.entriesText.trim());

    final raw = await _callAI(
      config: config,
      systemPrompt: systemPrompt,
      userContent: userBuffer.toString(),
      maxTokens: 1600,
      userPrefix: '',
      timeout: monthlyRequestTimeout,
    );

    return const MonthlyReportParser().parseAIResponse(
      rawResponse: raw,
      source: source,
    );
  }

  Future<String> generateCoach({
    required String diaryContext,
    required AIConfig config,
  }) async {
    if (!config.isUsable) {
      throw Exception('今日回顾尚未配置，请前往设置');
    }

    final trimmed = config.coachPrompt?.trim();
    final basePrompt =
        (trimmed != null && trimmed.isNotEmpty && !trimmed.contains('第一人称'))
        ? trimmed
        : defaultCoachPrompt;
    final effectivePrompt = '$basePrompt\n\n$_coachGuardrails';

    return _callAI(
      config: config,
      systemPrompt: effectivePrompt,
      userContent: diaryContext,
      maxTokens: 800,
      userPrefix: '今天日记内容：\n',
    );
  }

  static CoachGenerationParts splitCoachResultLikeWeb(String raw) {
    final actionMatch = RegExp(
      r'(?:###\s+)?\*{0,2}\s*(?:🎯|🌙)\s*\*{0,2}\s*(?:行动建议|明日寄语|明日行动|明天建议)\s*\*{0,2}\s*\n?([\s\S]*?)(?=(?:###\s+)?\*{0,2}\s*💬\s*\*{0,2}\s*暖心鼓励\s*\*{0,2}|$)',
    ).firstMatch(raw);

    final actionContent = _cleanActionForReplace(
      actionMatch?.group(1)?.trim() ?? '',
    );
    final lizhiContent = _cleanCoachForReplace(
      actionMatch != null
          ? raw
                .replaceAll(actionMatch.group(0)!, '')
                .replaceAll(RegExp(r'\n{3,}'), '\n\n')
                .trim()
          : raw.trim(),
    );

    return CoachGenerationParts(
      lizhiContent: lizhiContent,
      actionContent: actionContent,
    );
  }

  static String _cleanActionForReplace(String text) {
    return text
        .split('\n')
        .map(_stripGeneratedListMarker)
        .where((line) => line.isNotEmpty)
        .join('\n')
        .trim();
  }

  static String _cleanCoachForReplace(String text) {
    final output = <String>[];
    var paragraph = <String>[];

    void flushParagraph() {
      if (paragraph.isEmpty) return;
      output.add(paragraph.join(' '));
      paragraph = [];
    }

    for (final rawLine in text.split('\n')) {
      final raw = rawLine.trim();
      if (raw.isEmpty) {
        flushParagraph();
        continue;
      }

      // Try to detect and extract a module title from this line
      final extracted = _extractModuleTitle(raw);
      if (extracted != null) {
        flushParagraph();
        output.add(extracted.title);
        if (extracted.body != null) {
          paragraph.add(extracted.body!);
        }
      } else {
        final body = _cleanBodyText(raw);
        if (body.isNotEmpty) paragraph.add(body);
      }
    }
    flushParagraph();

    return output.join('\n').trim();
  }

  /// Returns (normalizedTitle, remainingBody) if the line contains a module title.
  /// If the line is just a title, body is null.
  /// If the line starts with a module emoji but no recognized keyword, returns null.
  static ({String title, String? body})? _extractModuleTitle(String raw) {
    // Strip markdown artifacts for matching
    var cleaned = raw
        .replaceAll('**', '')
        .replaceAll(RegExp(r'#{1,3}\s*'), '')
        .replaceAll('【', '')
        .replaceAll('】', '')
        .trim();

    if (cleaned.isEmpty) return null;

    // Check which module this is and get the normalized title
    final normTitle = _normalizeTitle(cleaned);
    if (normTitle == null) return null;

    // Find the actual title text position in the original line.
    // The original line might be: "📌 **模式识别** 今天你展现了……"
    // or: "📌 模式识别：今天你展现了……"

    // Find where the title part ends in the ORIGINAL string.
    // Strategy: find the normalized title text position, and body starts after it.
    final normText = _titleTextFor(normTitle); // e.g., "模式识别"
    final rawNoMD = raw
        .replaceAll('**', '')
        .replaceAll(RegExp(r'#{1,3}\s*'), '')
        .replaceAll('【', '')
        .replaceAll('】', '')
        .replaceAll(RegExp(r'^\d+\.\s*'), '')
        .trim();

    final idx = rawNoMD.indexOf(normText);
    if (idx == -1) return (title: normTitle, body: null);

    final afterTitle = rawNoMD
        .substring(idx + normText.length)
        .replaceFirst(RegExp(r'^[：:\s]+'), '')
        .trim();

    if (afterTitle.isEmpty) return (title: normTitle, body: null);

    final body = _cleanBodyText(afterTitle);
    return (title: normTitle, body: body.isEmpty ? null : body);
  }

  static String? _normalizeTitle(String cleaned) {
    if (_matchesModuleTitle(cleaned, const ['模式识别', '主要模式', '主要模式与趋势'])) {
      return '📌 模式识别';
    }
    if (_matchesModuleTitle(cleaned, const ['矛盾指出', '潜在矛盾', '可能的矛盾'])) {
      return '⚠️ 矛盾指出';
    }
    if (_matchesModuleTitle(cleaned, const [
      '暖心鼓励',
      '温暖鼓励',
      '温暖结语',
      '最后，想对你说',
      '最后想对你说',
    ])) {
      return '💬 暖心鼓励';
    }
    return null;
  }

  static bool _matchesModuleTitle(String text, List<String> aliases) {
    final normalized = _stripLeadingModulePrefix(text);
    for (final alias in aliases) {
      if (normalized == alias) return true;
      if (normalized.startsWith(alias) &&
          _hasTitleBoundary(normalized, alias.length)) {
        return true;
      }
    }
    return false;
  }

  static String _stripLeadingModulePrefix(String text) {
    var result = text
        .replaceFirst(RegExp(r'^(?:[-•·.\s]+|\d+\.\s*)+'), '')
        .trim();
    for (final emoji in ['📌', '⚠️', '⚠', '🎯', '💬']) {
      if (result.startsWith(emoji)) {
        result = result.substring(emoji.length).trim();
        break;
      }
    }
    return result;
  }

  static bool _hasTitleBoundary(String text, int index) {
    if (index >= text.length) return true;
    final next = text[index];
    return next.trim().isEmpty ||
        next == ':' ||
        next == '：' ||
        next == '与' ||
        next == '和';
  }

  static String _titleTextFor(String normTitle) {
    switch (normTitle) {
      case '📌 模式识别':
        return '模式识别';
      case '⚠️ 矛盾指出':
        return '矛盾指出';
      case '💬 暖心鼓励':
        return '暖心鼓励';
      default:
        return normTitle;
    }
  }

  static String _cleanBodyText(String text) {
    return text
        .replaceAll('**', '')
        .replaceAll(RegExp(r'^[-•·.\s]+'), '')
        .trim();
  }

  static String _stripGeneratedListMarker(String line) {
    return line.trim().replaceFirst(RegExp(r'^(?:[-•·.\s])+'), '').trim();
  }

  String _buildSystemPrompt({
    required EntryType entryType,
    required TagConfig tagConfig,
    String? customPrompt,
  }) {
    final trimmed = customPrompt?.trim();
    final effectivePrompt = (trimmed != null && trimmed.isNotEmpty)
        ? trimmed
        : defaultPolishPrompt;

    final hint = switch (entryType) {
      EntryType.quickNote => '这是一条随手记录。',
      EntryType.reflection =>
        '这是一条觉察与迭代记录。判断这条觉察属于哪个生活领域（亲子/工作/技术/学习/生活），从该领域中选择适合的主题。',
      EntryType.happiness => '这是一条小确幸记录。',
    };

    final tagSection = _buildTagSection(tagConfig);

    return '$effectivePrompt\n\n$hint\n\n$tagSection';
  }

  static String _buildTagSection(TagConfig tagConfig) {
    final domainsSection = tagConfig.domains
        .map((d) {
          final topics = d.topics.map((t) => '  - ${t.name}').join('\n');
          return '- ${d.name}:\n$topics';
        })
        .join('\n');

    final methodsSection = tagConfig.methods
        .map((m) => '- ${m.name}')
        .join('\n');

    return '''
【固定标签规则】
1. 必须在末尾附上 2-3 个 hashtag，格式为 #领域 #主题 [#可选方法]。
2. hashtag 必须从以下可选标签中选择，不允许创造新标签。
3. 标签必须尽量符合：
   - 1 个领域 domain
   - 1 个主题 topic
   - 0-1 个方法 method
4. 标签放在正文之后，独占一行，不要混在正文中。

【可选领域及主题】
$domainsSection

【可选方法】
$methodsSection

【输出格式】
正文内容
#领域 #主题 [#可选方法]''';
  }

  static String chatUrl(String baseUrl) {
    var url = baseUrl.trim();
    while (url.endsWith('/')) {
      url = url.substring(0, url.length - 1);
    }
    if (url.endsWith('/v1') || url.endsWith('/v1beta/openai')) {
      return '$url/chat/completions';
    }
    return '$url/v1/chat/completions';
  }

  static bool _usesOfficialDeepSeekApi(String baseUrl) {
    return Uri.tryParse(baseUrl.trim())?.host.toLowerCase() ==
        'api.deepseek.com';
  }

  static bool _usesBeijingBailianFlash(String chatUrl, String model) {
    final uri = Uri.tryParse(chatUrl);
    // 百炼扩展参数仅用于确认过的官方端点与模型，不传给兼容网关。
    return model == 'qwen3.7-flash' &&
        uri != null &&
        uri.scheme == 'https' &&
        uri.host.toLowerCase() == 'dashscope.aliyuncs.com' &&
        uri.port == 443 &&
        uri.userInfo.isEmpty &&
        uri.path == '/compatible-mode/v1/chat/completions' &&
        !uri.hasQuery &&
        !uri.hasFragment;
  }

  static bool _usesOpenCodeGoEndpoint(String baseUrl) {
    final uri = Uri.tryParse(baseUrl.trim());
    return uri?.host.toLowerCase() == 'opencode.ai' &&
        uri!.path.startsWith('/zen/go');
  }

  void dispose() {
    _http.close();
  }
}

class CoachGenerationParts {
  final String lizhiContent;
  final String actionContent;

  const CoachGenerationParts({
    required this.lizhiContent,
    required this.actionContent,
  });
}

class AIConnectionResult {
  final bool success;
  final String message;

  const AIConnectionResult.success() : success = true, message = '连接成功';

  const AIConnectionResult.failure(this.message) : success = false;
}

class AIRequestException implements Exception {
  final int statusCode;

  const AIRequestException(this.statusCode);

  @override
  String toString() => 'AI 请求失败 ($statusCode)';
}

class AIProviderException implements Exception {
  final String message;

  const AIProviderException(this.message);

  @override
  String toString() => message;
}
