import Foundation
import Testing
@testable import KWWKAI
@testable import KWWKCli

@Suite("TrustedRouter login")
struct TrustedRouterAuthTests {
    private static let id = TrustedRouter.providerId

    /// Runs `body` with a list read moments ago, so that nobody is asked.
    private func withListedModels(_ body: () async throws -> Void) async throws {
        try await withSharedAPIRegistry {
            await APIRegistry.shared.unregisterScope(Self.id)
            TrustedRouter.listings.keep([
                TrustedRouter.row(id: "anthropic/claude-sonnet-5", name: "Listed Sonnet"),
                TrustedRouter.row(id: "z-ai/glm-5.3", name: "Listed GLM"),
                TrustedRouter.row(id: "trustedrouter/auto", name: "Listed Auto"),
            ], for: "")
            defer { ModelsCatalog.unregister(provider: Self.id) }
            try await body()
            await APIRegistry.shared.unregisterScope(Self.id)
        }
    }

    @Test("a stored key starts on the default model, the login's own or the override, from the live list")
    func storedKey() async throws {
        try await withListedModels {
            let dir = FileManager.default.temporaryDirectory
                .appendingPathComponent("kwwk-trustedrouter-\(UUID().uuidString.prefix(8))")
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: dir) }
            let store = try OAuthStore(url: dir.appendingPathComponent("oauth.json"))
            try await store.set(OAuthCredentials(access: "sk-tr-test", refresh: "", expires: .max), for: Self.id)

            let resolved = try #require(try await registerStored(storeId: Self.id, store: store))
            #expect(resolved.model.name == "Listed Sonnet")
            #expect(resolved.modelLabel == "anthropic/claude-sonnet-5 · TrustedRouter")
            let auth = try #require(try await resolved.authResolver?(resolved.model, nil))
            #expect(auth.token == "sk-tr-test")
            #expect(auth.scheme == .bearer)
            // The key stays with the login: the shared wire carries none.
            let wire = await APIRegistry.shared.provider(scope: Self.id, api: "openai-completions")
            #expect((wire as? OpenAICompletionsProvider)?.defaultAPIKey == nil)
            #expect((wire as? OpenAICompletionsProvider)?.extraHeaders == ["X-Title": "kwwk"])

            try await store.set(
                OAuthCredentials(
                    access: "sk-tr-test", refresh: "", expires: .max,
                    extras: ["defaultModel": .string("z-ai/glm-5.3")]
                ),
                for: Self.id
            )
            #expect(try await registerStored(storeId: Self.id, store: store)?.model.name == "Listed GLM")
            let launched = try await registerAllStored(store: store, modelOverride: "trustedrouter/auto")
            #expect(launched.model.id == "trustedrouter/auto")
            #expect(launched.model.name == "Listed Auto")
        }
    }

    @Test("TRUSTEDROUTER_API_KEY starts on the default model or the one named", arguments: [
        (nil, "anthropic/claude-sonnet-5"),
        ("trustedrouter/z-ai/glm-5.3", "z-ai/glm-5.3"),
        ("trustedrouter/auto", "trustedrouter/auto"),
    ] as [(String?, String)])
    func environmentKey(asked: String?, id: String) async throws {
        try await withListedModels {
            let resolved = try #require(await resolveEnvAuth(
                modelOverride: asked,
                environment: ["TRUSTEDROUTER_API_KEY": "sk-tr-env"]
            ))
            #expect(resolved.model.id == id)
            #expect(resolved.model.name.hasPrefix("Listed"))
            #expect(resolved.model.provider == Self.id)
            #expect(resolved.modelLabel == "\(id) · TrustedRouter (env)")
            #expect(try await resolved.authResolver?(resolved.model, nil)?.token == "sk-tr-env")
        }
    }

    @Test("TrustedRouter is an API-key login with a key of its own")
    func listed() {
        guard case .apiKey(let fields, let extrasKeys)? = loginProviders.first(where: { $0.id == Self.id })?.flow else {
            Issue.record("trustedrouter has no API-key login")
            return
        }
        #expect(fields.map(\.key) == ["apiKey", "defaultModel"])
        #expect(extrasKeys == ["defaultModel"])
        #expect(providerDisplayName(forStoreId: Self.id) == "TrustedRouter")
        #expect(EnvAPIKeys.envVars[Self.id] == ["TRUSTEDROUTER_API_KEY"])
        #expect(EnvAPIKeys.envVars["openrouter"] == ["OPENROUTER_API_KEY"])
    }
}
