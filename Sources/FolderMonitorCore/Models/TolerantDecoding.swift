import Foundation

extension KeyedDecodingContainer {
    /// Decodes a value, falling back to a default when the key is absent, so settings files written by
    /// an older version keep loading after new options are added. A present but malformed value still throws.
    func value<T: Decodable>(_ key: Key, default fallback: T) throws -> T {
        try decodeIfPresent(T.self, forKey: key) ?? fallback
    }
}
