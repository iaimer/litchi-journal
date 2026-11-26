import 'tag_config.dart';

/// Flutter 端内置标签配置。
///
/// 与服务端默认标签表保持一致，用于远程标签配置暂不可用时的只读兜底。
class DefaultTagConfig {
  DefaultTagConfig._();

  static const value = TagConfig(
    domains: [
      TagDomain(
        id: 'parenting',
        name: '亲子',
        description: '共同经历、照护、教育与成长记录',
        order: 0,
        topics: [
          TagTopic(
            id: 'parenting-play',
            name: '陪伴日常',
            description: '一起活动、游戏、出行和日常共处',
            order: 0,
          ),
          TagTopic(
            id: 'parenting-growth',
            name: '成长观察',
            description: '阶段变化、语言表达、新技能与身体照护记录',
            order: 1,
          ),
          TagTopic(
            id: 'parenting-explore',
            name: '自主探索',
            description: '自信、独立和主动尝试',
            order: 2,
          ),
          TagTopic(
            id: 'parenting-guide',
            name: '情绪引导',
            description: '情绪安抚、沟通商量、规则与教育引导',
            order: 3,
          ),
        ],
      ),
      TagDomain(
        id: 'work',
        name: '工作',
        description: '职业任务和职场活动',
        order: 1,
        topics: [
          TagTopic(
            id: 'work-task',
            name: '任务执行',
            description: '具体工作任务与日常推进',
            order: 0,
          ),
          TagTopic(
            id: 'work-problem',
            name: '问题解决',
            description: '工作中遇到的异常、难点和排查处理',
            order: 1,
          ),
          TagTopic(
            id: 'work-efficiency',
            name: '效率管理',
            description: '工作节奏、流程优化与效率提升',
            order: 2,
          ),
        ],
      ),
      TagDomain(
        id: 'tech',
        name: '技术',
        description: '开发、调试与工具工作流实践',
        order: 2,
        topics: [
          TagTopic(
            id: 'tech-impl',
            name: '开发实现',
            description: '编码、功能开发与脚本制作',
            order: 0,
          ),
          TagTopic(
            id: 'tech-debug',
            name: '排错调试',
            description: '报错排查、环境排错与调试',
            order: 1,
          ),
          TagTopic(
            id: 'tech-tools',
            name: '工具折腾',
            description: '软件、插件、AI 工具与工作流折腾',
            order: 2,
          ),
        ],
      ),
      TagDomain(
        id: 'study',
        name: '学习',
        description: '知识学习、阅读笔记与语言练习',
        order: 3,
        topics: [
          TagTopic(
            id: 'study-knowledge',
            name: '知识学习',
            description: '课程、视频、播客或系统性知识学习',
            order: 0,
          ),
          TagTopic(
            id: 'study-reading',
            name: '阅读笔记',
            description: '读书、文章阅读及随感摘录笔记',
            order: 1,
          ),
          TagTopic(
            id: 'study-language',
            name: '语言学习',
            description: '外语练习、口语与词汇积累',
            order: 2,
          ),
        ],
      ),
      TagDomain(
        id: 'life',
        name: '生活',
        description: '个人生活日常',
        order: 4,
        topics: [
          TagTopic(
            id: 'life-daily',
            name: '日常记录',
            description: '没有明确场景的日常琐事与随记',
            order: 0,
          ),
          TagTopic(
            id: 'life-consume',
            name: '消费种草',
            description: '商品种草、对比、购买与使用体验',
            order: 1,
          ),
          TagTopic(
            id: 'life-feeling',
            name: '情绪感受',
            description: '个人心情、状态与情绪记录',
            order: 2,
          ),
          TagTopic(
            id: 'life-interest',
            name: '兴趣娱乐',
            description: '游戏、音乐、爱好与休闲放松',
            order: 3,
          ),
        ],
      ),
    ],
    methods: [
      TagMethod(
        id: 'reflect',
        name: '反思',
        description: '对自身行为和思考的回顾',
        order: 0,
      ),
      TagMethod(
        id: 'methodology',
        name: '方法论',
        description: '系统化的方法和流程',
        order: 1,
      ),
      TagMethod(
        id: 'problem-analysis',
        name: '问题分析',
        description: '分析问题原因和解决方案',
        order: 2,
      ),
      TagMethod(id: 'remember', name: '回忆', description: '对过去经历的回忆', order: 3),
    ],
  );
}
