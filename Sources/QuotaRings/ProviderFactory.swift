import Foundation

enum ProviderFactory {
    static func makeProviders(config: QuotaConfig) -> [String: QuotaProvider] {
        var providers: [String: QuotaProvider] = [:]
        for key in config.enabledProviders {
            switch key {
            case "mac": providers[key] = BatteryProvider()
            case "codex": providers[key] = CodexProvider(allowTokenRefresh: config.allowTokenRefresh)
            case "gemini":
                providers[key] = AntigravityProvider(locateBinary: { [path = config.agyBinaryPath] in
                    AntigravityProvider.findBinary(configuredPath: path)
                })
            case "grok": providers[key] = GrokProvider(allowTokenRefresh: config.allowTokenRefresh)
            case "mcode": providers[key] = MiniMaxProvider()
            case "deepseek":
                providers[key] = DeepSeekProvider(apiKey: { [key = config.deepseekApiKey] in
                    await DeepSeekProvider.resolveKey(configured: key)
                })
            default: continue
            }
        }
        return providers
    }
}
