import Foundation

extension AndroidOffload {
    public enum PhoneDeletion: Sendable, Equatable {
        case deleted
        /// It was no longer on the phone.
        case gone
        /// Still on the phone, and why.
        case kept(String)

        public var isOff: Bool { if case .kept = self { false } else { true } }
    }

    /// Delete files from the phone without copying them: footage the person has decided against. There is no way
    /// back, so each file must still be the size it was listed at, only files go (never a folder), and one counts
    /// as deleted only once the phone no longer has it. Answers in the order of `files`.
    public static func deleteFromPhone(_ files: [RemoteFile], serial: String) -> [PhoneDeletion] {
        if IPhone.isIPhone(serial) {
            // Photos belong to the phone's photo library, recordings to their apps' folders.
            let roll = files.filter { IPhoneRoll.holds($0.path) }
            if roll.isEmpty { return IPhone.delete(files, serial: serial) }
            var photos = IPhoneRoll.delete(roll, serial: serial).makeIterator()
            let others = files.filter { !IPhoneRoll.holds($0.path) }
            var recordings = (others.isEmpty ? [] : IPhone.delete(others, serial: serial)).makeIterator()
            return files.map { (IPhoneRoll.holds($0.path) ? photos.next() : recordings.next()) ?? .kept("not listed") }
        }
        return files.map { file in
            guard file.path.hasPrefix("/"), !file.path.split(separator: "/").contains("..") else {
                return .kept("not a file on the phone")
            }
            let q = shQuote(file.path)
            let script = "if [ ! -e \(q) ]; then echo gone; elif [ ! -f \(q) ]; then echo notfile; "
                + "elif [ \"$(stat -c %s \(q))\" != \(file.size) ]; then echo changed; "
                + "else rm -f \(q); if [ -e \(q) ]; then echo kept; else echo deleted; fi; fi"
            do {
                let out = try shell(script, serial: serial, timeout: 30).trimmingCharacters(in: .whitespacesAndNewlines)
                switch out.split(separator: "\n").last.map(String.init) {
                case "deleted": return .deleted
                case "gone": return .gone
                case "changed": return .kept("it changed on the phone since it was listed")
                case "notfile": return .kept("not a file")
                default: return .kept("the phone refused")
                }
            } catch { return .kept("\(error)") }
        }
    }
}

extension IPhone {
    /// As above, for the two app folders. Each folder is read before and after: what it lists decides.
    static func delete(_ files: [AndroidOffload.RemoteFile], serial: String) -> [AndroidOffload.PhoneDeletion] {
        func parent(_ path: String) -> String { (path as NSString).deletingLastPathComponent }
        func read(_ folders: Set<String>) -> [String: Result<[String: AndroidOffload.RemoteEntry], Error>] {
            Dictionary(uniqueKeysWithValues: folders.map { dir in
                (dir, Result { Dictionary(try listFolder(dir, serial: serial).map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a }) })
            })
        }
        let folders = Set(files.map { parent($0.path) })
        let before = read(folders)
        var answers: [AndroidOffload.PhoneDeletion?] = []
        for file in files {
            guard let (app, remote) = resolve(file.path) else { answers.append(.kept("not a file in a camera folder")); continue }
            switch before[parent(file.path)] {
            case .success(let listed)?:
                guard let now = listed[file.path] else { answers.append(.gone); continue }
                guard !now.isDirectory else { answers.append(.kept("not a file")); continue }
                guard now.size == file.size else {
                    answers.append(.kept("it changed on the phone since it was listed")); continue
                }
                do {
                    _ = try afc(app, serial: serial, ["rm", remote], timeout: 30)
                    answers.append(nil)          // asked; the second reading says whether it happened
                } catch { answers.append(.kept("\(error)")) }
            case .failure(let error)?: answers.append(.kept("\(error)"))
            case nil: answers.append(.kept("not listed"))
            }
        }
        let asked = Set(zip(files, answers).filter { $0.1 == nil }.map { parent($0.0.path) })
        let after = read(asked)
        return zip(files, answers).map { file, answer in
            if let answer { return answer }
            switch after[parent(file.path)] {
            case .success(let listed)?: return listed[file.path] == nil ? .deleted : .kept("the iPhone refused")
            case .failure(let error)?: return .kept("could not confirm it was deleted: \(error)")
            case nil: return .kept("could not confirm it was deleted")
            }
        }
    }
}
