import XCTest
import Combine
@testable import ReactiveData

final class DataStateTests: XCTestCase {

    func testLoadingState() {
        let state = DataState<String>.loading
        XCTAssertTrue(state.isLoading)
        XCTAssertNil(state.value)
        XCTAssertNil(state.error)
    }

    func testReadyState() {
        let state = DataState<String>.ready("hello")
        XCTAssertFalse(state.isLoading)
        XCTAssertEqual(state.value, "hello")
        XCTAssertNil(state.error)
    }

    func testFailureState() {
        let error = NSError(domain: "test", code: 1)
        let state = DataState<String>.failure(error)
        XCTAssertFalse(state.isLoading)
        XCTAssertNil(state.value)
        XCTAssertNotNil(state.error)
    }

    func testMap() {
        let state = DataState<Int>.ready(5)
        let mapped = state.map { String($0) }
        XCTAssertEqual(mapped.value, "5")
    }

    func testMapLoading() {
        let state = DataState<Int>.loading
        let mapped: DataState<String> = state.map { String($0) }
        XCTAssertTrue(mapped.isLoading)
    }

    func testMapFailure() {
        let error = NSError(domain: "test", code: 1)
        let state = DataState<Int>.failure(error)
        let mapped: DataState<String> = state.map { String($0) }
        XCTAssertNotNil(mapped.error)
    }
}

final class ReactiveDataTests: XCTestCase {

    var cancellables = Set<AnyCancellable>()

    override func tearDown() {
        cancellables.removeAll()
        super.tearDown()
    }

    // MARK: - Init & State

    func testInitialStateIsLoading() {
        let rd = ReactiveData<String> {
            Just("value").setFailureType(to: Error.self).eraseToAnyPublisher()
        }
        XCTAssertTrue(rd.state.isLoading)
        XCTAssertNil(rd.currentValue)
    }

    // MARK: - getPublisher

    func testGetPublisherEmitsValue() {
        let expectation = expectation(description: "value received")
        let rd = ReactiveData<String> {
            Just("hello").setFailureType(to: Error.self).eraseToAnyPublisher()
        }

        rd.getPublisher()
            .sink(
                receiveCompletion: { _ in },
                receiveValue: { value in
                    XCTAssertEqual(value, "hello")
                    expectation.fulfill()
                }
            )
            .store(in: &cancellables)

        waitForExpectations(timeout: 1)
        XCTAssertEqual(rd.currentValue, "hello")
    }

    func testGetPublisherHandlesFailure() {
        let testError = NSError(domain: "test", code: 42)
        let expectation = expectation(description: "failure received")
        let rd = ReactiveData<String> {
            Fail(error: testError).eraseToAnyPublisher()
        }

        rd.getPublisher()
            .sink(
                receiveCompletion: { completion in
                    if case .failure = completion {
                        expectation.fulfill()
                    }
                },
                receiveValue: { _ in }
            )
            .store(in: &cancellables)

        waitForExpectations(timeout: 1)
        XCTAssertNotNil(rd.state.error)
    }

    func testGetPublisherNilClosureReturnsError() {
        let expectation = expectation(description: "unavailable error")
        let rd = ReactiveData<String> { nil }

        rd.getPublisher()
            .sink(
                receiveCompletion: { completion in
                    if case .failure(let error) = completion,
                       error is ReactiveDataError {
                        expectation.fulfill()
                    }
                },
                receiveValue: { _ in }
            )
            .store(in: &cancellables)

        waitForExpectations(timeout: 1)
    }

    func testInFlightDeduplication() {
        var callCount = 0
        let subject = PassthroughSubject<String, Error>()
        let rd = ReactiveData<String> {
            callCount += 1
            return subject.eraseToAnyPublisher()
        }

        // Two calls should return the same in-flight publisher
        let pub1 = rd.getPublisher()
        let pub2 = rd.getPublisher()

        let exp1 = expectation(description: "pub1")
        let exp2 = expectation(description: "pub2")

        pub1.sink(receiveCompletion: { _ in }, receiveValue: { v in
            XCTAssertEqual(v, "shared")
            exp1.fulfill()
        }).store(in: &cancellables)

        pub2.sink(receiveCompletion: { _ in }, receiveValue: { v in
            XCTAssertEqual(v, "shared")
            exp2.fulfill()
        }).store(in: &cancellables)

        subject.send("shared")
        subject.send(completion: .finished)

        waitForExpectations(timeout: 1)
        XCTAssertEqual(callCount, 1, "Publisher closure should only be called once for in-flight requests")
    }

    // MARK: - reload

    func testReload() {
        var callCount = 0
        let rd = ReactiveData<Int> {
            callCount += 1
            return Just(callCount).setFailureType(to: Error.self).eraseToAnyPublisher()
        }

        rd.reload()
        XCTAssertEqual(rd.currentValue, 1)

        rd.reload()
        XCTAssertEqual(rd.currentValue, 2)
    }

    func testSilentReloadKeepsCurrentValue() {
        let exp = expectation(description: "states collected")
        var states: [DataState<String>] = []

        let rd = ReactiveData<String> {
            Just("value").setFailureType(to: Error.self).eraseToAnyPublisher()
        }

        // First load
        rd.reload()

        rd.getStateSubject()
            .prefix(2)
            .collect()
            .sink { collected in
                states = collected
                exp.fulfill()
            }
            .store(in: &cancellables)

        rd.reload(silentReload: true)

        waitForExpectations(timeout: 1)
        // Silent reload should not emit .loading between ready states
        let loadingCount = states.filter { $0.isLoading }.count
        XCTAssertEqual(loadingCount, 0, "Silent reload should not transition through loading state")
    }

    // MARK: - push

    func testPushValue() {
        let rd = ReactiveData<String> { nil }
        rd.push(value: "manual")
        XCTAssertEqual(rd.currentValue, "manual")
        XCTAssertEqual(rd.state.value, "manual")
    }

    func testPushError() {
        let rd = ReactiveData<String> { nil }
        let error = NSError(domain: "test", code: 1)
        rd.push(error: error)
        XCTAssertNotNil(rd.state.error)
        XCTAssertNil(rd.currentValue)
    }

    // MARK: - uninitialize

    func testUninitialize() {
        let rd = ReactiveData<String> {
            Just("value").setFailureType(to: Error.self).eraseToAnyPublisher()
        }
        rd.reload()
        XCTAssertEqual(rd.currentValue, "value")

        rd.uninitialize()
        XCTAssertTrue(rd.state.isLoading)
        XCTAssertNil(rd.currentValue)
    }

    // MARK: - awaitValue

    func testAwaitValue() {
        let expectation = expectation(description: "await value")
        let rd = ReactiveData<String> {
            Just("awaited").setFailureType(to: Error.self).eraseToAnyPublisher()
        }

        rd.awaitValue()
            .sink { value in
                XCTAssertEqual(value, "awaited")
                expectation.fulfill()
            }
            .store(in: &cancellables)

        waitForExpectations(timeout: 1)
    }

    // MARK: - requireValue

    func testRequireValueSuccess() {
        let expectation = expectation(description: "require value")
        let rd = ReactiveData<String> {
            Just("required").setFailureType(to: Error.self).eraseToAnyPublisher()
        }

        rd.requireValue()
            .sink(
                receiveCompletion: { _ in },
                receiveValue: { value in
                    XCTAssertEqual(value, "required")
                    expectation.fulfill()
                }
            )
            .store(in: &cancellables)

        waitForExpectations(timeout: 1)
    }

    func testRequireValueFailure() {
        let testError = NSError(domain: "test", code: 99)
        let expectation = expectation(description: "require value failure")
        let rd = ReactiveData<String> {
            Fail(error: testError).eraseToAnyPublisher()
        }

        rd.requireValue()
            .sink(
                receiveCompletion: { completion in
                    if case .failure = completion {
                        expectation.fulfill()
                    }
                },
                receiveValue: { _ in }
            )
            .store(in: &cancellables)

        waitForExpectations(timeout: 1)
    }

    // MARK: - getStateSubject

    func testGetStateSubjectTriggersReloadOnLoading() {
        var reloaded = false
        let rd = ReactiveData<String> {
            reloaded = true
            return Just("auto").setFailureType(to: Error.self).eraseToAnyPublisher()
        }

        _ = rd.getStateSubject()
        XCTAssertTrue(reloaded)
    }

    func testGetStateSubjectDoesNotReloadOnReady() {
        var callCount = 0
        let rd = ReactiveData<String> {
            callCount += 1
            return Just("v\(callCount)").setFailureType(to: Error.self).eraseToAnyPublisher()
        }

        rd.reload()
        XCTAssertEqual(callCount, 1)

        _ = rd.getStateSubject()
        XCTAssertEqual(callCount, 1, "Should not reload when already in ready state")
    }

    // MARK: - getValuesSubject

    func testGetValuesSubjectEmitsOnlyValues() {
        let expectation = expectation(description: "value emitted")
        let rd = ReactiveData<String> {
            Just("only-value").setFailureType(to: Error.self).eraseToAnyPublisher()
        }

        rd.getValuesSubject()
            .first()
            .sink { value in
                XCTAssertEqual(value, "only-value")
                expectation.fulfill()
            }
            .store(in: &cancellables)

        waitForExpectations(timeout: 1)
    }

    func testGetValuesSubjectTriggersReloadOnFailure() {
        var callCount = 0
        let rd = ReactiveData<String> {
            callCount += 1
            return Just("v\(callCount)").setFailureType(to: Error.self).eraseToAnyPublisher()
        }

        // Put in failure state
        rd.push(error: NSError(domain: "test", code: 1))
        XCTAssertNotNil(rd.state.error)

        _ = rd.getValuesSubject()
        XCTAssertEqual(callCount, 1, "Should reload when in failure state")
    }
}
