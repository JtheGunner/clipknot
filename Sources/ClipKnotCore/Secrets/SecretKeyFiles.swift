/// How files of private keys are built that do not use the frame of PEM: the format of PuTTY and
/// the one of RFC 4716, which commercial SSH servers and `puttygen` write.
///
/// Nothing in these expressions goes back over what it has read, and a second header ends the
/// search for the end of the first. So text full of headers is read once.
enum SecretKeyFiles {
    /// A line break with what mail and code put next to it: indentation, the `>` of a quoted
    /// message, or `\n` written out in a string.
    private static let lineBreak = #"(?:[ \t]{0,16}+(?:\r\n?+|\n|\\r\\n|\\n)[ \t>|]{0,16}+){1,3}+"#

    /// The Base64 of a key. All lines but the last have the same length. The last one may be cut
    /// off, but a word such as `Thanks` below the key is none of it. So a last line of fewer than 16
    /// characters counts only with a `=` at its end, unless what follows shows that the key goes on.
    private static let encodedLines =
        "(?:" + lineBreak + #"[A-Za-z0-9+/]{60,8192}+={0,2}+){0,400}+"#
        + "(?:" + lineBreak
        + #"(?:[A-Za-z0-9+/]{16,59}+={0,2}+|(?:[A-Za-z0-9+/]{4}){0,3}(?:[A-Za-z0-9+/]{3}=|[A-Za-z0-9+/]{2}==))"#
        + #"(?![A-Za-z0-9+/=]))?+"#

    /// From `PuTTY-User-Key-File-` up to and including `Private-MAC`, or up to the end of the
    /// private lines. What stands in front of `Private-Lines` is public, so a file without them
    /// holds no secret.
    static let putty =
        #"PuTTY-User-Key-File-[0-9]{1,2}+:"#
        + #"(?:[^P]{1,512}+|P(?!uTTY-User-Key-File-|rivate-Lines:)){0,2048}+"#
        + #"Private-Lines:[ \t]{0,4}+[0-9]{1,4}+"#
        // At least one line that is no mask: the first is only checked here.
        + "(?=" + lineBreak + "[A-Za-z0-9+/]{16})" + encodedLines
        // In front of the MAC, a last line of any length belongs to the key.
        + "(?:(?:" + lineBreak + #"(?!Private-)[A-Za-z0-9+/]{1,59}+={0,2}+)?+"#
        + lineBreak + #"Private-(?:MAC|Hash):(?:[ \t]{0,4}+[0-9A-Fa-f]{1,128}+)?+)?+"#

    /// From `---- BEGIN SSH2 … PRIVATE KEY ----` to its end, or up to the end of the Base64. Like
    /// in PEM, a header alone counts as a key that was copied in part.
    static let ssh2 =
        #"(?<!-)---- BEGIN SSH2 (?:ENCRYPTED )?+PRIVATE KEY ----(?!-)"#
        + #"(?:(?:[^-]{1,512}+|-(?!--- (?:BEGIN|END) )){0,2048}+"#
        + #"---- END SSH2 (?:ENCRYPTED )?+PRIVATE KEY ----(?!-)"#
        + "|(?:" + lineBreak + #"[A-Za-z][A-Za-z0-9\-]{0,63}+:(?:[^\r\n\\]|\\(?!r|n)){0,1024}+"#
        // A long comment goes on behind a `\` at the end of its line.
        + #"(?:(?<=\\)\r?+\n[^\r\n]{0,1024}+){0,4}+){0,16}+"# + encodedLines + ")"
}
