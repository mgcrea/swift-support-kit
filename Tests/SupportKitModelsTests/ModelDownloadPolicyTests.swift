import Foundation
import SupportKitModels
import Testing

struct ModelDownloadPolicyTests {
  typealias Policy = ModelDownloadPolicy

  @Test func privateSessions() {
    let config = Policy.configuration
    #expect(config !== Policy.configuration)
    #expect(config.httpCookieStorage == nil)
    #expect(!config.httpShouldSetCookies)
    #expect(config.urlCache == nil)
  }

  @Test func freeSpaceBoundary() {
    let needed: Int64 = (1 << 30) + 10
    #expect(Policy.insufficientSpace(downloadBytes: 10, available: needed) == nil)
    #expect(Policy.insufficientSpace(downloadBytes: 10, available: needed - 1) == needed)
    #expect(
      Policy.insufficientSpace(downloadBytes: 10, available: needed - 1, reclaiming: 1) == nil)
    #expect(Policy.insufficientSpace(downloadBytes: 10, available: .max, reclaiming: 1) == nil)
    #expect(Policy.insufficientSpace(downloadBytes: .max, available: 1) == Int64.max)
  }
}
