@testable import GrowthBook
import XCTest

final class CachedFeaturesTests: XCTestCase {
    private final class Cache: NSObject, CachingLayer {
        var content = [String: Data]()
        var featureReads = 0

        func saveContent(fileName: String, content: Data) { self.content[fileName] = content }
        func getContent(fileName: String) -> Data? {
            if fileName == Constants.featureCache { featureReads += 1 }
            return content[fileName]
        }
        func setCacheKey(_ key: String) {}
        func clearCache() { content = [:] }
        func setCustomCachePath(_ path: String) {}
        func setSystemCacheDirectory(_ directory: CacheDirectory) {}
    }

    private final class Network: NSObject, NetworkProtocol {
        var response: Data?
        var requests = 0

        func consumeGETRequest(url: String, successResult: @escaping (Data) -> Void, errorResult: @escaping (Error) -> Void) {
            respond(successResult, errorResult)
        }
        func consumePOSTRequest(url: String, params: [String: Any], successResult: @escaping (Data) -> Void, errorResult: @escaping (Error) -> Void) {
            respond(successResult, errorResult)
        }
        private func respond(_ successResult: (Data) -> Void, _ errorResult: (Error) -> Void) {
            requests += 1
            if let response { successResult(response) } else { errorResult(URLError(.notConnectedToInternet)) }
        }
    }

    private let key = [UInt8](repeating: 7, count: 16)

    func testCachedFeaturesReplaceTheCacheReadAndStayOffline() throws {
        let cache = Cache()
        cache.content[Constants.featureCache] = Data(#"{"flag":{"defaultValue":"stored"}}"#.utf8)
        let network = Network()
        let reader = makeBuilder(cache, network).initializer()
        XCTAssertEqual(reader.evalFeature(id: "flag").value?.string, "stored")
        let readsPerClient = cache.featureReads
        cache.featureReads = 0
        network.requests = 0

        let client = makeBuilder(cache, network).setCachedFeatures(reader.getFeatures()).initializer()

        XCTAssertEqual(client.evalFeature(id: "flag").value?.string, "stored")
        XCTAssertEqual(cache.featureReads, readsPerClient - 1)
        XCTAssertEqual(network.requests, 1)
    }

    func testResponseReplacesCachedFeatures() throws {
        let cache = Cache()
        let network = Network()
        network.response = try encryptedResponse(#"{"flag":{"defaultValue":"remote"}}"#)
        let features = try JSONDecoder().decode(Features.self, from: Data(#"{"flag":{"defaultValue":"stored"}}"#.utf8))

        let client = makeBuilder(cache, network).setCachedFeatures(features).initializer()

        XCTAssertEqual(client.evalFeature(id: "flag").value?.string, "remote")
        XCTAssertNotNil(cache.content[Constants.featureCache])
    }

    func testPlainJSONIsNotTakenForEncryptedFeatures() {
        XCTAssertNil(Crypto().getFeaturesFromEncryptedFeatures(
            encryptedString: #"{"flag":{"defaultValue":1.5}}"#,
            encryptionKey: Data(key).base64EncodedString()
        ))
    }

    private func makeBuilder(_ cache: Cache, _ network: Network) -> GrowthBookBuilder {
        GrowthBookBuilder(
            apiHost: "https://example.invalid",
            clientKey: "sdk-test",
            encryptionKey: Data(key).base64EncodedString(),
            attributes: ["id": "user"],
            trackingCallback: { _, _ in },
            refreshHandler: { _ in },
            backgroundSync: false,
            remoteEval: true,
            ttlSeconds: 0
        )
        .setCachingManager(cachingManager: cache)
        .setNetworkDispatcher(networkDispatcher: network)
    }

    private func encryptedResponse(_ features: String) throws -> Data {
        let iv = [UInt8](repeating: 3, count: 16)
        let cipher = try Crypto().encrypt(key: key, iv: iv, plainText: Array(features.utf8))
        let encrypted = Data(iv).base64EncodedString() + "." + Data(cipher).base64EncodedString()
        return try JSONSerialization.data(withJSONObject: ["encryptedFeatures": encrypted])
    }
}
