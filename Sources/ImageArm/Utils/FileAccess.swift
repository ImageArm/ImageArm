import Foundation

/// Droits, partages nominatifs (ACL), étiquettes et verrou d'un fichier.
enum FileAccess {
    static func isLocked(_ path: String) -> Bool {
        var info = stat()
        guard lstat(path, &info) == 0 else { return false }
        return info.st_flags & UInt32(UF_IMMUTABLE | SF_IMMUTABLE | UF_APPEND | SF_APPEND) != 0
    }

    /// Lève ce qui empêcherait de supprimer un fichier temporaire : verrou, ACL.
    static func makeRemovable(_ path: String) {
        var info = stat()
        guard lstat(path, &info) == 0, info.st_mode & S_IFMT != S_IFLNK else { return }
        if info.st_flags & UInt32(UF_IMMUTABLE | UF_APPEND) != 0 {
            lchflags(path, info.st_flags & ~UInt32(UF_IMMUTABLE | UF_APPEND))
        }
        try? setACL(nil, of: path)
    }

    /// Une copie de travail hérite de la lecture seule et des ACL de l'original,
    /// et les outils ne peuvent alors plus la réécrire.
    static func makeWritable(_ path: String) {
        try? setACL(nil, of: path)
        chmod(path, S_IRUSR | S_IWUSR)
    }

    /// Recopie groupe, droits, ACL et attributs étendus — ni les dates, qui
    /// suivent leur propre réglage, ni le propriétaire, réservé à root.
    /// Tout est tenté ; la première erreur est levée à la fin.
    static func copyAccess(from source: String, to destination: String) throws {
        var firstError: Error?
        func attempt(_ step: () throws -> Void) {
            do { try step() } catch { firstError = firstError ?? error }
        }

        // Le mode et les ACL en dernier : ils peuvent interdire les étapes précédentes.
        attempt { try setACL(nil, of: destination) }
        attempt { try check(copyfile(source, destination, nil, copyfile_flags_t(COPYFILE_XATTR))) }
        attempt {
            var original = stat()
            var current = stat()
            try check(stat(source, &original))
            try check(stat(destination, &current))
            var mode = original.st_mode & 0o777
            if original.st_gid != current.st_gid, chown(destination, uid_t.max, original.st_gid) != 0 {
                firstError = firstError ?? POSIXError(POSIXErrorCode(rawValue: errno) ?? .EPERM)
                // Un autre groupe ne reçoit pas plus que ce qui était ouvert à tous.
                mode &= ~0o070 | (mode & 0o007) << 3
            }
            try check(chmod(destination, mode))
        }
        attempt {
            let acl = acl_get_file(source, ACL_TYPE_EXTENDED)
            // Sans ACL : ENOENT, ou ENOTSUP sur un disque qui ne les connaît pas.
            if acl == nil, errno != ENOENT, errno != ENOTSUP { try check(-1) }
            try setACL(acl, of: destination)
        }

        if let firstError { throw firstError }
    }

    /// `nil` retire les ACL présentes.
    private static func setACL(_ acl: acl_t?, of path: String) throws {
        if acl == nil {
            guard let present = acl_get_file(path, ACL_TYPE_EXTENDED) else { return }
            acl_free(UnsafeMutableRawPointer(present))
        }
        guard let value = acl ?? acl_init(0) else { throw POSIXError(.ENOMEM) }
        defer { acl_free(UnsafeMutableRawPointer(value)) }
        try check(acl_set_file(path, ACL_TYPE_EXTENDED, value))
    }

    private static func check(_ status: Int32) throws {
        guard status != 0 else { return }
        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
    }
}
