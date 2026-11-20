import Foundation

/// Settings for one batch run: what look to apply, where the files go and how they are encoded.
///
/// Persisted between launches with one deliberate exception: the destination folder is *not*
/// stored. A stale destination path (an external drive, a deleted folder) would otherwise make a
/// later run silently write somewhere the user no longer expects; "next to each source file" is
/// the safe default every launch.
struct BatchSettings: Codable, Equatable {
    /// The preset the user picked in the batch panel, for display only. The actual pixel
    /// settings live in `adjustments` so a custom editor look can be applied unchanged.
    var presetID: String?
    var adjustments: Adjustments
    var format: ExportFormat
    var quality: Double
    /// nil = write next to each source file.
    var destinationFolder: URL?
    var suffix: String
    var overwriteExisting: Bool

    // MARK: Filename limits

    /// APFS/HFS+ reject names longer than 255 UTF-8 bytes. The base name and suffix are budgeted
    /// separately so a very long source name still leaves room for the suffix and the extension.
    static let maxBaseUTF8Bytes = 160
    static let maxSuffixUTF8Bytes = 72
    /// Highest numeric suffix tried before naming gives up with a clear error. 9,999 files with
    /// the same stem in one folder is far beyond any real batch; refusing is better than silently
    /// reusing a name.
    static let maximumCollisionNumber = 9_999

    static func preset(_ id: String) -> BatchSettings {
        let preset = Preset.preset(id: id) ?? Preset.builtIn[1]
        return BatchSettings(
            presetID: preset.id,
            adjustments: preset.adjustments,
            format: .jpeg,
            quality: 0.92,
            destinationFolder: nil,
            suffix: "-PixBird",
            overwriteExisting: false
        )
    }

    static var `default`: BatchSettings {
        preset("clean")
    }

    var resolvedAdjustments: Adjustments {
        adjustments.clamped()
    }

    /// Applies a preset to these settings (keeps output options intact) and keeps
    /// `presetID`/`adjustments` consistent. A caller that supplies a hand-edited look instead sets
    /// `presetID = nil` (the batch panel shows it as "Current Look").
    mutating func applyPreset(_ preset: Preset) {
        presetID = preset.id
        adjustments = preset.adjustments
    }

    // MARK: Validation

    /// A copy safe to use for rendering: clamped quality and adjustments, sanitised suffix and a
    /// `presetID` that does not reference a stale/unknown preset.
    ///
    /// Validation is idempotent and pure, so it is also applied to decoded persisted settings and
    /// to settings arriving from the CLI (`--quality 7`, `--suffix '/bad:name'`).
    func normalised() -> BatchSettings {
        var settings = self
        settings.quality = quality.clamped(to: 0...1)
        settings.suffix = Self.truncated(
            Self.sanitisedSuffix(settings.suffix),
            maxUTF8Bytes: Self.maxSuffixUTF8Bytes
        )
        settings.adjustments = settings.adjustments.clamped()
        if let presetID = settings.presetID, Preset.preset(id: presetID) == nil {
            // Unknown stale preset id: behave as a custom look rather than mislabel the picker.
            settings.presetID = nil
        }
        return settings
    }

    /// Localization key for the suffix warning, or nil when it is fine. An empty suffix is allowed
    /// (the output keeps the source name) but should be surfaced because it makes collisions much
    /// more likely; illegal characters are stripped, which is surprising enough to mention.
    var suffixWarningKey: String? {
        let trimmed = suffix.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return "batch.warning.emptySuffix"
        }
        if Self.sanitisedSuffix(suffix) != suffix.trimmingCharacters(in: .whitespacesAndNewlines) {
            return "batch.warning.cleanedSuffix"
        }
        if suffix.utf8.count > Self.maxSuffixUTF8Bytes {
            return "batch.warning.longSuffix"
        }
        return nil
    }

    /// Human-readable warning about the suffix, in the current interface language.
    var suffixWarning: String? {
        suffixWarningKey.map { L.t($0) }
    }

    /// Removes characters that can never appear in a file name (`/`, `:`) and control characters.
    /// Works on Unicode scalars so emoji and accented names are preserved. Deterministic: the same
    /// suffix always sanitises to the same text.
    static func sanitisedSuffix(_ raw: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in raw.unicodeScalars {
            switch scalar.value {
            case 0x00...0x1F, 0x7F:
                continue
            case 0x2F, 0x3A: // "/" and ":"
                continue
            default:
                scalars.append(scalar)
            }
        }
        return String(scalars).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Truncates a string on a Character boundary without exceeding `maxUTF8Bytes`.
    static func truncated(_ text: String, maxUTF8Bytes: Int) -> String {
        guard text.utf8.count > maxUTF8Bytes else { return text }
        var result = ""
        result.reserveCapacity(maxUTF8Bytes)
        var used = 0
        for character in text {
            let size = character.utf8.count
            if used + size > maxUTF8Bytes { break }
            result.append(character)
            used += size
        }
        return result
    }

    // MARK: Output location and name

    /// Resolved output directory for one source file.
    func outputDirectory(for source: URL) -> URL {
        (destinationFolder ?? source.deletingLastPathComponent()).standardizedFileURL
    }

    /// Resolved output file name (without collision handling). The suffix is sanitised here as
    /// well, so even a settings value that bypassed `normalised()` cannot produce an invalid path.
    func outputFileName(for source: URL) -> String {
        let extensionName = format.fileExtension
        var base = Self.truncated(
            source.deletingPathExtension().lastPathComponent,
            maxUTF8Bytes: Self.maxBaseUTF8Bytes
        )
        if base.isEmpty { base = "PixBird" }
        let suffixPart = Self.truncated(
            Self.sanitisedSuffix(suffix),
            maxUTF8Bytes: Self.maxSuffixUTF8Bytes
        )
        return "\(base)\(suffixPart).\(extensionName)"
    }

    // MARK: Persistence

    private static let defaultsKey = "PixBird.batchSettings"

    /// The settings as written to disk: validated, with the destination folder intentionally
    /// omitted so a later launch cannot restore a stale/unwritable path.
    var persistedSnapshot: BatchSettings {
        var snapshot = normalised()
        snapshot.destinationFolder = nil
        return snapshot
    }

    static func loadPersisted(from defaults: UserDefaults = .standard) -> BatchSettings {
        guard let data = defaults.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(BatchSettings.self, from: data) else {
            return .default
        }
        // Belt and braces: never restore a destination folder, and validate values written by an
        // older build (or hand-edited defaults).
        var settings = decoded
        settings.destinationFolder = nil
        return settings.normalised()
    }

    func persist(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(persistedSnapshot) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }
}
