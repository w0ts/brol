import CapsCanaveralCore
import Foundation

/// Reads Caps Canaveral's picks file, which the standalone app shares. An unreadable one is kept, never overwritten.
enum PickLoader {
    struct Loaded {
        let memory: PickMemory
        /// False when the unreadable file is still in place: saving would overwrite it.
        let isWritable: Bool
        let problem: String?
    }

    static func load(_ store: PickStore, now: Date) -> Loaded {
        do {
            return Loaded(memory: try store.load(), isWritable: true, problem: nil)
        } catch {
            let aside = store.fileURL.deletingPathExtension()
                .appendingPathExtension("unreadable-\(Int(now.timeIntervalSince1970)).json")
            do {
                try FileManager.default.moveItem(at: store.fileURL, to: aside)
                return Loaded(memory: PickMemory(), isWritable: true, problem:
                    "The launcher starts with an empty memory. The old file was kept as "
                        + "\(aside.lastPathComponent).\n\n\(error.localizedDescription)")
            } catch let moveError {
                return Loaded(memory: PickMemory(), isWritable: false, problem:
                    "The picks file was left untouched and nothing will be learned.\n\n"
                        + "\(error.localizedDescription)\n\(moveError.localizedDescription)")
            }
        }
    }
}
