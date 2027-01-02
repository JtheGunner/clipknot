import Foundation

/// What the user attached to a clipboard entry and did with it: pin, star, "more/less like this",
/// pastes and pasteboards.
enum ContentMarks {
    /// Moves all of it from one entry to another, which keeps what it has itself. In a pasteboard
    /// that holds both, the target keeps its place and its shortcut, and takes the other shortcut
    /// only if it has none. The caller deletes `source` and refreshes the ranking of `target`.
    static func move(from source: Int64, to target: Int64, in connection: Connection) throws {
        let ids: [SQLValue] = [.int(target), .int(source)]
        try connection.execute(
            """
            UPDATE contents SET
                pinned = max(pinned, (SELECT pinned FROM contents WHERE id = ?2)),
                starred = max(starred, (SELECT starred FROM contents WHERE id = ?2)),
                feedback = max(-?3, min(?3,
                    feedback + (SELECT feedback FROM contents WHERE id = ?2)))
            WHERE id = ?1
            """, ids + [.int(Int64(ItemActions.feedbackLimit))])
        try connection.execute(
            "UPDATE paste_events SET content_id = ?1 WHERE content_id = ?2", ids)
        try connection.execute(
            "UPDATE feedback_events SET content_id = ?1 WHERE content_id = ?2", ids)
        try movePasteboards(ids, in: connection)
    }

    private static func movePasteboards(_ ids: [SQLValue], in connection: Connection) throws {
        // Leaves the rows of pasteboards that hold the target already.
        try connection.execute(
            "UPDATE OR IGNORE pasteboard_items SET content_id = ?1 WHERE content_id = ?2", ids)
        let left = try connection.query(
            """
            SELECT pasteboard_id, shortcut FROM pasteboard_items
            WHERE content_id = ? AND shortcut IS NOT NULL
            """, [ids[1]]
        ) { (pasteboard: $0.int(0), shortcut: $0.text(1)) }
        // A shortcut is unique, so it has to be free before the target can take it.
        try connection.execute("DELETE FROM pasteboard_items WHERE content_id = ?", [ids[1]])
        for item in left {
            try connection.execute(
                """
                UPDATE pasteboard_items SET shortcut = ?
                WHERE pasteboard_id = ? AND content_id = ? AND shortcut IS NULL
                """, [.text(item.shortcut), .int(item.pasteboard), ids[0]])
        }
    }
}
