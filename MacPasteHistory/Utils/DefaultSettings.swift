import Foundation

enum DefaultSettings {
    static let clipboardPollingInterval: TimeInterval = 0.5
    static let periodicCleanupInterval: TimeInterval = 30 * 60
    static let periodicCleanupCaptureThreshold = 50
    static let classificationMaxInspectionCharacters = 65_536
    static let previewImageCacheCountLimit = 200
    static let previewImageCacheByteLimit = 32 * 1024 * 1024
    static let appIconCacheCountLimit = 64
    static let maxTextHistoryCount = 1_000
    static let maxImageHistoryCount = 100
    static let maxImageSizeInBytes = 20 * 1024 * 1024
    static let totalStorageCapInBytes = 250 * 1024 * 1024
    static let historyRetentionDays = 30
    static let captureEventAggregationRetentionDays = 30
    static let shouldRecordText = true
    static let shouldRecordImage = true
    static let filterSensitiveContent = true
    static let automaticPasteEnabled = false
    static let inlineAIPolishEnabled = false
    static let inlineAITranslateEnabled = false
    static let screenshotWorkbenchEnabled = false
    static let screenshotOCREnabled = false
    static let screenshotTranslateEnabled = false
    static let screenshotScrollingEnabled = false
    static let screenshotAutoCopyResult = false
    static let aiModelIdentifier = "deepseek-v4-flash"
    static let aiTranslationTarget = AITranslationTarget.simplifiedChinese
    static let inlineAITranslationTarget = AITranslationTarget.english
    static let screenshotTranslationTarget = AITranslationTarget.simplifiedChinese
    static let maxRolePromptCharacters = 4_000
    static let inlineAIPolishRolePrompt = """
    你是一位专业的文字编辑与表达优化助手。请在严格保留原文核心含义、语种、段落结构、代码与专有名词的前提下，优化用户文本的语法、措辞、逻辑衔接与表达自然度，使其更清晰得体。仅直接输出优化后的文本，不要添加任何解释、前后缀或外层引号。
    """
    static let inlineAITranslateRolePrompt = """
    你是一位精通多语种互译的专业翻译专家。请将用户提供的文本准确、自然、地道地翻译为 {{target_language}}，严格保留原有的段落换行、格式、代码片段、URL 与专有名词。仅直接输出翻译后的结果，不要添加任何解释、前后缀或外层引号。
    """
}
