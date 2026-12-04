import Foundation

enum AIRolePromptResolver {
    static let targetLanguagePlaceholder = "{{target_language}}"

    static func resolvePolishPrompt(_ configuredPrompt: String) -> String {
        let trimmed = configuredPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? DefaultSettings.inlineAIPolishRolePrompt : trimmed
        return String(base.prefix(DefaultSettings.maxRolePromptCharacters))
    }

    static func resolveTranslationPrompt(
        _ configuredPrompt: String,
        target: AITranslationTarget
    ) -> String {
        let trimmed = configuredPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let template = trimmed.isEmpty ? DefaultSettings.inlineAITranslateRolePrompt : trimmed
        let bounded = String(template.prefix(DefaultSettings.maxRolePromptCharacters))

        if bounded.contains(targetLanguagePlaceholder) {
            return bounded.replacingOccurrences(
                of: targetLanguagePlaceholder,
                with: target.promptLabel
            )
        }
        return """
        \(bounded)
        Target language: \(target.promptLabel). Return only the translated text.
        """
    }
}
