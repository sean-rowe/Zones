import Foundation

/// Where Zones sells. Checkout runs through Stripe; licensing runs through
/// our own server on the same domain as the update feed.
public enum ZonesStoreConfig {
    public static let checkoutURL: URL? = URL(string: "https://zones.pinyridgelabs.com/#pricing")
    public static let appcastURL: URL? = URL(string: "https://zones.pinyridgelabs.com/appcast.xml")
    public static let apiBase: URL? = URL(string: "https://zones.pinyridgelabs.com/api/licenses")
}

/// Talks to Zones's license server and remembers the answer.
///
/// Activation happens once, online, and writes the key and the instance id
/// to the keychain. After that the install is licensed on the cached
/// activation; revalidation runs opportunistically and only an explicit
/// answer from the server — valid or not — changes anything. No network, no
/// change: a laptop on a plane keeps its license.
public final class LicenseStore {
    public static let shared = LicenseStore()

    /// What the server gave this Mac when it accepted a key.
    public struct Activation: Codable, Equatable, Sendable {
        public let key: String
        public let instanceID: String

        /// - Parameters:
        ///   - key: The license key that was activated.
        ///   - instanceID: The server's name for this Mac's seat.
        public init(key: String, instanceID: String) {
            self.key = key
            self.instanceID = instanceID
        }
    }

    /// Why an activation did not happen.
    public enum ActivationError: Error, Equatable, Sendable {
        /// The key was turned down, by the app or by the server.
        case refused(reason: String)
        /// The server gave no usable answer.
        case unreachable
    }

    /// The server's endpoints, as path components under `apiBase`.
    private enum Endpoint {
        static let activate = "activate"
        static let validate = "validate"
        static let deactivate = "deactivate"
    }

    /// The names of the JSON fields exchanged with the server.
    private enum Field {
        static let licenseKey = "license_key"
        static let instanceName = "instance_name"
        static let instanceID = "instance_id"
        static let activated = "activated"
        static let instance = "instance"
        static let identifier = "id"
        static let error = "error"
        static let valid = "valid"
        static let deactivated = "deactivated"
    }

    public static let keychainService = KeychainItem.zonesService
    public static let keychainAccount = "license-activation"
    public static let apiBase = ZonesStoreConfig.apiBase

    /// Said when a key does not have the shape of a Zones key.
    static let malformedKeyReason = "That does not look like a Zones license key"

    /// Said when the server refuses without giving a reason.
    static let unexplainedRefusalReason = "the store refused this key"

    /// What this Mac is called when it has no name of its own.
    private static let unnamedMachine = "Mac"

    /// How long the server is given to answer, in seconds.
    private static let requestTimeout: TimeInterval = 10

    private static let jsonContentType = "application/json"
    private static let contentTypeHeader = "Content-Type"
    private static let acceptHeader = "Accept"
    private static let postMethod = "POST"

    /// The keychain entry the activation is kept in.
    private static let keychainItem = KeychainItem(account: keychainAccount)

    /// Seam: tests script the network. The completion runs on the main queue.
    public lazy var transport: (URLRequest, @escaping (Data?, Error?) -> Void) -> Void = Self.send

    /// Seam: tests script the keychain read. A test run never reads the real one.
    public lazy var readActivation: () -> Activation? = {
        guard !RuntimeEnvironment.isRunningTests else {
            return nil
        }

        return Self.keychainReadActivation()
    }

    /// Seam: tests script the keychain write. A test run never writes the real one.
    public lazy var writeActivation: (Activation?) -> Void = { activation in
        guard !RuntimeEnvironment.isRunningTests else {
            return
        }

        Self.keychainWriteActivation(activation)
    }

    /// Seam: the identifier this Mac's seat is tied to.
    public var machineIdentifier: () -> String = { MachineIdentity.identifier() }

    /// The one answer the trial gate needs.
    public var isActivated: Bool { readActivation() != nil }

    /// Makes one with the real clock, stores and network; tests swap the seams.
    public init() {}

    /// Activates a key against the server and remembers the instance.
    ///
    /// - Parameters:
    ///   - key: The key as typed or pasted; surrounding space and case are forgiven.
    ///   - completion: Called once with success, or with why the key was not activated.
    public func activate(key: String, completion: @escaping (Result<Void, ActivationError>) -> Void) {
        let candidate = key.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()

        // The check used to read "looks like a key, or is not empty", which
        // let anything through that was not blank.
        guard LicenseURL.looksLikeLicenseKey(candidate) else {
            completion(.failure(.refused(reason: Self.malformedKeyReason)))

            return
        }

        let body = [
            Field.licenseKey: candidate,
            Field.instanceName: Host.current().localizedName ?? Self.unnamedMachine,
            Field.instanceID: machineIdentifier(),
        ]

        request(Endpoint.activate, body: body) { [weak self] json in
            guard let self else {
                return
            }

            completion(self.recordActivation(of: candidate, answer: json))
        }
    }

    /// Revalidates the remembered activation when the store can be reached.
    /// Only an explicit verdict changes anything; silence keeps the cache.
    ///
    /// - Parameter completion: Called once with whether the install is still licensed.
    public func revalidateRemembered(completion: @escaping (Bool) -> Void = { _ in }) {
        guard let activation = readActivation() else {
            completion(false)

            return
        }

        request(Endpoint.validate, body: Self.seatBody(for: activation)) { [weak self] json in
            guard let isValid = json?[Field.valid] as? Bool else {
                // Unreachable — the cached activation stands.
                completion(true)

                return
            }

            if !isValid {
                self?.writeActivation(nil)
            }

            completion(isValid)
        }
    }

    /// Deactivates on this machine so the seat can be used elsewhere.
    ///
    /// - Parameter completion: Called once with whether the server released
    ///   the seat; with no answer from the server the seat is taken as released.
    public func deactivate(completion: @escaping (Bool) -> Void = { _ in }) {
        guard let activation = readActivation() else {
            completion(true)

            return
        }

        request(Endpoint.deactivate, body: Self.seatBody(for: activation)) { [weak self] json in
            self?.writeActivation(nil)
            completion((json?[Field.deactivated] as? Bool) ?? true)
        }
    }

    // MARK: - Answers

    /// Reads the server's answer to an activation and remembers a success.
    ///
    /// - Parameters:
    ///   - key: The key that was sent.
    ///   - json: The server's answer, or nil when there was none.
    /// - Returns: Success, or why the key was not activated.
    private func recordActivation(of key: String, answer json: [String: Any]?) -> Result<Void, ActivationError> {
        guard let json else {
            return .failure(.unreachable)
        }

        guard (json[Field.activated] as? Bool) == true,
              let instance = json[Field.instance] as? [String: Any],
              let instanceID = instance[Field.identifier] as? String else {
            let reason = json[Field.error] as? String ?? Self.unexplainedRefusalReason

            return .failure(.refused(reason: reason))
        }

        writeActivation(Activation(key: key, instanceID: instanceID))

        return .success(())
    }

    /// The fields that name an activated seat to the server.
    ///
    /// - Parameter activation: The remembered activation.
    /// - Returns: The request body for validating or releasing that seat.
    private static func seatBody(for activation: Activation) -> [String: String] {
        [
            Field.licenseKey: activation.key,
            Field.instanceID: activation.instanceID,
        ]
    }

    // MARK: - HTTP

    /// Posts JSON to one of the server's endpoints.
    ///
    /// - Parameters:
    ///   - endpoint: The path component under the API base.
    ///   - body: The fields to send.
    ///   - completion: Called once with the answer's JSON object, or nil when
    ///     the request could not be made or the answer was not a JSON object.
    private func request(_ endpoint: String, body: [String: String],
                         completion: @escaping ([String: Any]?) -> Void) {
        guard let urlRequest = Self.makeRequest(endpoint, body: body) else {
            completion(nil)

            return
        }

        transport(urlRequest) { data, error in
            completion(Self.jsonObject(from: data, error: error))
        }
    }

    /// Builds the request for an endpoint.
    ///
    /// - Parameters:
    ///   - endpoint: The path component under the API base.
    ///   - body: The fields to send.
    /// - Returns: The request, or nil when the API base or the body cannot be formed.
    private static func makeRequest(_ endpoint: String, body: [String: String]) -> URLRequest? {
        guard let base = apiBase else {
            ZonesLog.error("License", "the license server address is not a valid URL")

            return nil
        }

        guard let payload = try? JSONSerialization.data(withJSONObject: body) else {
            ZonesLog.error("License", "could not encode the \(endpoint) request")

            return nil
        }

        var urlRequest = URLRequest(url: base.appendingPathComponent(endpoint))
        urlRequest.httpMethod = postMethod
        urlRequest.setValue(jsonContentType, forHTTPHeaderField: contentTypeHeader)
        urlRequest.setValue(jsonContentType, forHTTPHeaderField: acceptHeader)
        urlRequest.httpBody = payload
        urlRequest.timeoutInterval = requestTimeout

        return urlRequest
    }

    /// Reads a response as a JSON object.
    ///
    /// - Parameters:
    ///   - data: The response body, if any.
    ///   - error: The transport's error, if any.
    /// - Returns: The object, or nil for a failed request or any other body.
    private static func jsonObject(from data: Data?, error: Error?) -> [String: Any]? {
        guard error == nil, let data else {
            return nil
        }

        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// The real transport: a URL session request answered on the main queue.
    ///
    /// - Parameters:
    ///   - request: The request to send.
    ///   - completion: Called once, on the main queue, with the body and any error.
    private static func send(_ request: URLRequest, completion: @escaping (Data?, Error?) -> Void) {
        let task = URLSession.shared.dataTask(with: request) { data, _, error in
            DispatchQueue.main.async { completion(data, error) }
        }

        task.resume()
    }

    // MARK: - Keychain

    /// Reads the remembered activation from the keychain.
    ///
    /// - Returns: The activation, or nil when none is stored or it cannot be read.
    private static func keychainReadActivation() -> Activation? {
        guard let stored = keychainItem.read() else {
            return nil
        }

        guard let activation = try? JSONDecoder().decode(Activation.self, from: stored) else {
            ZonesLog.error("License", "the stored activation could not be read; treating as unlicensed")

            return nil
        }

        return activation
    }

    /// Stores the activation in the keychain, or removes it.
    ///
    /// - Parameter activation: The activation to remember, or nil to forget it.
    private static func keychainWriteActivation(_ activation: Activation?) {
        guard let activation else {
            keychainItem.write(nil)

            return
        }

        guard let encoded = try? JSONEncoder().encode(activation) else {
            ZonesLog.error("License", "could not encode the activation; it was not saved")

            return
        }

        keychainItem.write(encoded)
    }
}
