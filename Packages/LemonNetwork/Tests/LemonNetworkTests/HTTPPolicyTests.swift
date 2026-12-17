import XCTest
@testable import LemonNetwork

final class HTTPPolicyTests: XCTestCase {
    func testRetryPolicyAttemptBudget() {
        let policy = HTTPRetryPolicy(maxAttempts: 3)
        XCTAssertTrue(policy.shouldRetry(statusCode: 503, attempt: 1))
        XCTAssertTrue(policy.shouldRetry(statusCode: 503, attempt: 2))
        XCTAssertFalse(policy.shouldRetry(statusCode: 503, attempt: 3))
    }

    func testRetryPolicyOnlyRetryableStatusCodes() {
        let policy = HTTPRetryPolicy()
        XCTAssertTrue(policy.shouldRetry(statusCode: 429, attempt: 1))
        XCTAssertTrue(policy.shouldRetry(statusCode: 502, attempt: 1))
        XCTAssertFalse(policy.shouldRetry(statusCode: 400, attempt: 1))
        XCTAssertFalse(policy.shouldRetry(statusCode: 403, attempt: 1))
    }

    func testRetryPolicyDoesNotRetryCancellation() {
        let policy = HTTPRetryPolicy(maxAttempts: 3)
        XCTAssertFalse(policy.shouldRetry(transportError: CancellationError(), attempt: 1))
        XCTAssertFalse(policy.shouldRetry(transportError: URLError(.cancelled), attempt: 1))
        XCTAssertTrue(policy.shouldRetry(transportError: URLError(.timedOut), attempt: 1))
    }

    /// 确定没有网络时不重试，否则断网后要等「超时 × 重试次数」才报错。
    func testRetryPolicyDoesNotRetryWhenDefinitelyOffline() {
        let policy = HTTPRetryPolicy(maxAttempts: 3)
        XCTAssertFalse(policy.shouldRetry(transportError: URLError(.notConnectedToInternet), attempt: 1))
        XCTAssertFalse(policy.shouldRetry(transportError: URLError(.dataNotAllowed), attempt: 1))
        XCTAssertTrue(policy.shouldRetry(transportError: URLError(.networkConnectionLost), attempt: 1))
    }

    /// 断网时 `waitsForConnectivity` 会一直等到资源超时，所以总超时不能太长。
    func testDefaultResourceTimeoutIsShort() {
        XCTAssertLessThanOrEqual(HTTPClientConfiguration.default.resourceTimeout, 20)
    }

    func testExponentialBackoffIsCapped() {
        let policy = HTTPRetryPolicy(maxAttempts: 5, baseDelay: 0.5, maxDelay: 2)
        XCTAssertEqual(policy.delay(forAttempt: 1), 0.5, accuracy: 0.001)
        XCTAssertEqual(policy.delay(forAttempt: 2), 1.0, accuracy: 0.001)
        XCTAssertEqual(policy.delay(forAttempt: 3), 2.0, accuracy: 0.001)
        XCTAssertEqual(policy.delay(forAttempt: 4), 2.0, accuracy: 0.001)
    }

    func testConfigurationPresets() {
        XCTAssertNotNil(HTTPClientConfiguration.default.userAgent)
        XCTAssertEqual(HTTPClientConfiguration.bangumi.userAgent, HTTPUserAgents.bangumi)
        XCTAssertEqual(HTTPClientConfiguration.bangumi.retryPolicy.maxAttempts, 3)
        XCTAssertNil(HTTPClientConfiguration.default.defaultHeaders["User-Agent"])
    }

    func testRateLimiterRespectsMinimumInterval() async throws {
        let limiter = RateLimiter(minimumInterval: 0.15)
        let start = Date()
        try await limiter.wait()
        try await limiter.wait()
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertGreaterThanOrEqual(elapsed, 0.14)
    }

    /// 并发等待者必须依次排队，不能同时醒来一起放行（否则会超过 Bangumi 1 req/s）。
    func testRateLimiterSpacesOutConcurrentWaiters() async throws {
        let limiter = RateLimiter(minimumInterval: 0.1)
        let start = Date()
        try await withThrowingTaskGroup(of: TimeInterval.self) { group in
            for _ in 0..<4 {
                group.addTask {
                    try await limiter.wait()
                    return Date().timeIntervalSince(start)
                }
            }
            var times = try await group.reduce(into: [TimeInterval]()) { $0.append($1) }
            times.sort()
            for index in 1..<times.count {
                XCTAssertGreaterThanOrEqual(times[index] - times[index - 1], 0.09)
            }
        }
    }
}
