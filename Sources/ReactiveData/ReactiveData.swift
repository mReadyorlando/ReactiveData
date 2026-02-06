import Combine
import Foundation

// MARK: - DataState

public enum DataState<Value> {
    case loading
    case ready(Value)
    case failure(Error)

    public var value: Value? {
        if case let .ready(value) = self {
            return value
        }
        return nil
    }

    public var isLoading: Bool {
        if case .loading = self {
            return true
        }
        return false
    }

    public var error: Error? {
        if case let .failure(error) = self {
            return error
        }
        return nil
    }

    public func map<NewValue>(transform: (Value) -> NewValue) -> DataState<NewValue> {
        switch self {
        case .loading:
            return .loading
        case .ready(let value):
            return .ready(transform(value))
        case .failure(let error):
            return .failure(error)
        }
    }
}

// MARK: - ReactiveDataError

public enum ReactiveDataError: Error, LocalizedError {
    case publisherUnavailable

    public var errorDescription: String? {
        switch self {
        case .publisherUnavailable:
            return "Publisher closure returned nil"
        }
    }
}

// MARK: - ReactiveData

public class ReactiveData<Value> {

    private let lock = NSLock()
    private var cancellable: AnyCancellable?

    private let publisherClosure: () -> (AnyPublisher<Value, Error>?)
    private var inFlightPublisher: AnyPublisher<Value, Error>?
    private var stateSubject = CurrentValueSubject<DataState<Value>, Never>(.loading)

    public init(publisherClosure: @escaping () -> (AnyPublisher<Value, Error>?)) {
        self.publisherClosure = publisherClosure
    }

    public var currentValue: Value? {
        stateSubject.value.value
    }

    public var state: DataState<Value> {
        stateSubject.value
    }

    public func getPublisher(silentReload: Bool = false) -> AnyPublisher<Value, Error> {
        lock.lock()
        defer { lock.unlock() }

        if let inFlightPublisher = inFlightPublisher {
            return inFlightPublisher
        }

        guard let publisher = publisherClosure() else {
            stateSubject.value = .failure(ReactiveDataError.publisherUnavailable)
            return Fail(error: ReactiveDataError.publisherUnavailable)
                .eraseToAnyPublisher()
        }

        if !silentReload {
            stateSubject.value = .loading
        }

        let shared = publisher
            .handleEvents(
                receiveOutput: { [weak self] value in
                    self?.stateSubject.value = .ready(value)
                },
                receiveCompletion: { [weak self] completion in
                    guard let self = self else { return }
                    if case .failure(let error) = completion {
                        self.stateSubject.value = .failure(error)
                    }
                    self.lock.lock()
                    self.inFlightPublisher = nil
                    self.lock.unlock()
                }
            )
            .share()
            .eraseToAnyPublisher()

        inFlightPublisher = shared
        return shared
    }

    public func reload(silentReload: Bool = false) {
        let publisher = getPublisher(silentReload: silentReload)
        let newCancellable = publisher
            .sink(receiveCompletion: { _ in }, receiveValue: { _ in })
        lock.lock()
        cancellable = newCancellable
        lock.unlock()
    }

    public func getStateSubject() -> AnyPublisher<DataState<Value>, Never> {
        switch stateSubject.value {
        case .ready:
            break
        case .failure, .loading:
            reload()
        }
        return stateSubject.eraseToAnyPublisher()
    }

    public func getValuesSubject() -> AnyPublisher<Value, Never> {
        switch stateSubject.value {
        case .ready:
            break
        case .failure, .loading:
            reload()
        }
        return stateSubject
            .compactMap { $0.value }
            .eraseToAnyPublisher()
    }

    public func awaitValue() -> AnyPublisher<Value, Never> {
        return getStateSubject()
            .compactMap { $0.value }
            .first()
            .eraseToAnyPublisher()
    }

    public func requireValue() -> AnyPublisher<Value, Error> {
        return getStateSubject()
            .compactMap { state -> Result<Value, Error>? in
                switch state {
                case .loading:
                    return nil
                case .ready(let value):
                    return .success(value)
                case .failure(let error):
                    return .failure(error)
                }
            }
            .first()
            .tryMap { try $0.get() }
            .eraseToAnyPublisher()
    }

    public func uninitialize() {
        lock.lock()
        cancellable?.cancel()
        cancellable = nil
        inFlightPublisher = nil
        lock.unlock()
        stateSubject.value = .loading
    }

    public func push(value: Value) {
        stateSubject.value = .ready(value)
    }

    public func push(error: Error) {
        stateSubject.value = .failure(error)
    }
}

// MARK: - Deprecated

extension ReactiveData {
    @available(*, deprecated, message: "Use push(value:) instead")
    public func pushValue(value: Value) {
        push(value: value)
    }
}
