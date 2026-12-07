class AIConfig {
  final bool enabled;
  final String name;
  final String baseUrl;
  final String apiKey;
  final String model;
  final String? polishPrompt;
  final String? coachPrompt;
  final String? monthlyInsightPrompt;

  const AIConfig({
    this.enabled = false,
    this.name = '',
    this.baseUrl = '',
    this.apiKey = '',
    this.model = '',
    this.polishPrompt,
    this.coachPrompt,
    this.monthlyInsightPrompt,
  });

  bool get isUsable =>
      enabled && baseUrl.isNotEmpty && apiKey.isNotEmpty && model.isNotEmpty;

  /// 解析后的模型名，DeepSeek 且 model 为空时回退到 deepseek-v4-flash。
  String get resolvedModel {
    if (model.isNotEmpty) return model;
    if (baseUrl.contains('deepseek')) return 'deepseek-v4-flash';
    return model;
  }

  factory AIConfig.fromJson(Map<String, dynamic> json) {
    return AIConfig(
      enabled: json['enabled'] as bool? ?? false,
      name: json['name'] as String? ?? '',
      baseUrl: json['baseUrl'] as String? ?? '',
      apiKey: json['apiKey'] as String? ?? '',
      model: json['model'] as String? ?? '',
      polishPrompt: json['polishPrompt'] as String?,
      coachPrompt: json['coachPrompt'] as String?,
      monthlyInsightPrompt: json['monthlyInsightPrompt'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'name': name,
        'baseUrl': baseUrl,
        'apiKey': apiKey,
        'model': model,
        if (polishPrompt != null) 'polishPrompt': polishPrompt,
        if (coachPrompt != null) 'coachPrompt': coachPrompt,
        if (monthlyInsightPrompt != null)
          'monthlyInsightPrompt': monthlyInsightPrompt,
      };

  @override
  String toString() =>
      'AIConfig(enabled: $enabled, name: $name, baseUrl: $baseUrl, model: $model, polishPrompt: ${polishPrompt != null ? 'set' : 'null'}, monthlyInsightPrompt: ${monthlyInsightPrompt != null ? 'set' : 'null'})';
}

class AIPreset {
  final String name;
  final String baseUrl;
  final String model;

  const AIPreset({
    required this.name,
    required this.baseUrl,
    required this.model,
  });
}

const aiPresets = [
  AIPreset(
    name: 'OpenAI API',
    baseUrl: 'https://api.openai.com',
    model: 'gpt-4o-mini',
  ),
  AIPreset(
    name: 'DeepSeek',
    baseUrl: 'https://api.deepseek.com',
    model: 'deepseek-v4-flash',
  ),
  AIPreset(
    name: '阿里云百炼',
    baseUrl: 'https://dashscope.aliyuncs.com/compatible-mode/v1',
    model: 'qwen3.7-flash',
  ),
  AIPreset(
    name: 'Gemini',
    baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai',
    model: 'gemini-3.5-flash-lite',
  ),
];
