# Sync between Macs without a shared cloud account: findings

Question: how can the clipboard history, pasteboards, filters and notes be synchronised between
the Macs of one person, without iCloud entitlements, without a shared cloud account and without
breaking the privacy statements of the README?

Answer: through an encrypted file per Mac in a folder the user chooses, off by default. The app
needs no account, no new entitlement and no network connection for it. This is a conditional yes:
the import merge that exists today must not run repeatedly as a sync, because it brings deleted
data back and does not transfer later changes. Stable identities and deletion records have to
come first. Mac-to-Mac over Bonjour is deferred, CloudKit is rejected as long as there is no
Developer ID. App Attest is not available on a Mac with any of them.

## Setup

| | |
|---|---|
| macOS | 27.3 (26C62) |
| Xcode | 27.3 (27C47) |
| Swift | 6.4.4 |
| Architecture | arm64 |

The findings come from three sources: the code of this repository, the headers of the macOS 27.3
SDK, and three local checks outside the repository. One check ran a small program, signed ad hoc
with the hardened runtime and no entitlements, against the Secure Enclave and App Attest. Another
ran `DataExporter`, `BackupImporter` and `CustomFilterLibrary` on temporary data that stood for two
Macs. The third stored throwaway items in the login keychain and tried the data protection keychain,
signed ad hoc and with the self-signed certificate. Nothing was synchronised between two real Macs.

## Comparison

| | Encrypted file in a chosen folder | Mac to Mac (Bonjour, Network.framework) | CloudKit with Developer ID |
|---|---|---|---|
| Account | None for the app. A cloud folder uses the account of its provider | None | iCloud account on every Mac |
| Entitlements and signing | Nothing new; self-signed is enough | No iCloud entitlement; local network access has to be allowed | iCloud container entitlement, Developer ID |
| Network connection by the app | No | Yes, in the local network | Yes, to Apple |
| Who sees what | The provider of the folder sees size, times and number of the files | Devices in the local network can see the advertised service | Apple stores the records and sees what is not encrypted |
| Both Macs awake at once | Not needed | Needed | Not needed |
| Key exchange | Random sync key, typed in once on the second Mac | The same key, used to authenticate the connection | None with Apple's encryption, otherwise the same key |
| Key in the Secure Enclave | Possible as a wrapper, small gain | Possible, small gain | Possible, small gain |
| Attestation (App Attest) | Not available | Not available | Not available |
| Conflict resolution | Own merge | Same merge | Same merge, plus changes on the server |
| Effort for the merge, shared by all | L | L | L |
| Effort for the option itself | M | L | L |
| Effect on "no network connections" | Stays true, needs an addition | No longer true | No longer true |
| Verdict | **Recommended, with conditions** | Deferred | Rejected without Developer ID |

Effort levels: S is one component, M is several components or a new user interface, L is a change
to the data model or a new subsystem with failure handling of its own.

## Findings

### What would be synchronised

The backup already collects most of the data in one value,
[`ExportDocument`](../Sources/ClipKnotCore/Export/ExportDocument.swift).

| Data | In `ExportDocument` | Missing for a sync |
|---|---|---|
| Clipboard history | Text, kind, pin, star, every copy with app, window title and address, images | RTF and HTML of a copied text, deletions |
| Pasteboards | Name, entries, shortcuts | Stable identity, deletions |
| Notes | Text, RTF, colour, position, times | Stable identity, deletions. A colour the user created is written as yellow (`exportedColor` in [`DataExporter`](../Sources/ClipKnotCore/Export/DataExporter.swift)) |
| Filters | No. They have their own file format, `FilterDocument` in [`CustomFilterLibrary`](../Sources/ClipKnotCore/Filters/CustomFilterLibrary.swift) | Everything. The filters have a UUID, but their import replaces it |

Snippets and templates are in `ExportDocument` too and could follow later with the same mechanism.
They are not part of this evaluation.

**Secrets**

- **Parked secrets are excluded from every option.** They stay in the keychain of the Mac that
  parked them. `DataExporter` leaves out parked entries, entries of the kind `secret`, and
  clipboard entries whose text, window title or address the detector flags. `BackupImporter` runs
  the detector again on the text of each entry that is not an image, and on the window title and
  address of every copy.
- **Notes, templates and the names and shortcuts of pasteboards are exported with their secrets.**
  `DataExporter` only counts those the detector flags, so the app can ask before it writes a file. A
  sync that runs by itself cannot ask each time. The parameters of filters are not checked at all.
- **Images are not checked.** The exporter skips the text check for image entries, so a screenshot
  of a password would leave the Mac, encrypted.
- **A secret the detector missed travels as well**, see
  [the known limits](secret-detection.md).
- **"Not a secret" exceptions stay local.** They are stored as a fingerprint made with a key from
  the keychain of that Mac ([`SecretParker`](../Sources/ClipKnotCore/Secrets/SecretParker.swift)).
  A text allowed on one Mac is skipped by the import on the other unless it is allowed there too,
  which errs on the safe side.

### Option 1: encrypted file in a folder of the user's choice

**Prerequisites**

- A folder that something else keeps in step: iCloud Drive, another sync client, a network share.
  It counts as "without a shared cloud account" because the app itself needs no account, no
  entitlement and no network connection.
- No new entitlement. A container of the app's own in iCloud does need one:
  `URLForUbiquityContainerIdentifier:` in `NSFileManager.h` refers to the
  `com.apple.developer.ubiquity-container-identifiers` entitlement and a team identifier. A folder
  the user picks avoids this API, and the app is not sandboxed
  ([`ClipKnot.entitlements`](../Resources/ClipKnot.entitlements)).
- Care with files that are not there yet. macOS marks a file as "dataless" with `SF_DATALESS`
  (`sys/stat.h`), and `NSFileVersion.h` describes conflict versions for cloud files that two
  computers saved. With one file per Mac, only one computer writes each file.

**Security**

- **A third party transfers the file.** The provider of the folder cannot read the content, but it
  sees the size, the times of change and the number of files, and therefore when and roughly how
  much the user copies. It can keep old versions, also of data the user has since deleted.
- **It can also withhold a file or put an old one back.** Authenticated encryption reveals a
  changed file, not an old one. The reader has to remember the highest sequence number per Mac.
- **Key exchange.** One Mac creates a random 256-bit sync key. The user types it in once on the
  second Mac, and both store it as a keychain item of its own. The database key is not involved:
  each Mac keeps its own, and a leaked sync key does not open a database file.
- **No copy button for the key.** A copy would sit on the clipboard, where other programs can read
  it. The marker of [`OwnCopyWriter`](../Sources/ClipKnotCore/Palette/OwnCopyWriter.swift) only
  keeps ClipKnot itself from storing it. A passphrase instead of the random key is not recommended:
  whoever has the file can try passphrases offline.
- **A lost Mac** means a new sync key on all others. Files already transferred stay readable with
  the old key.
- **Keychain protection** would be the same as for the database key today: the password and the
  access list of the login keychain, without a binding to the Mac. See
  [`DatabaseKeyStore`](../Sources/ClipKnotCore/Storage/DatabaseKeyStore.swift) and the rows on the
  keychain [below](#hardware-anchored-secure-enclave-and-attestation).

**Conflict resolution** is the main work, see
[below](#conflict-resolution-what-the-existing-merge-does).

**Effort: M** for the option itself: the encrypted container (S), the key with its user interface
(M), reading and writing the folder on a schedule (M). The merge comes on top.

### Option 2: Mac to Mac with Bonjour and Network.framework

**Prerequisites**

- Both Macs awake, in the same network, with the app running.
- The user's consent to local network access. `path.h` in Network.framework has
  `nw_path_unsatisfied_reason_local_network_denied` for a refusal, and `NSNetServices.h` names
  `NSBonjourServices` and `NSLocalNetworkUsageDescription` as required keys in `Info.plist`.
  [`bundle-app.sh`](../scripts/bundle-app.sh) writes neither today.

**Security**

- No third party stores anything. The advertised service shows other devices in the network that
  ClipKnot runs here.
- The app opens a port that others can reach. Today its only listener is a local socket file
  ([`ScriptSocketServer`](../Sources/ClipKnotCore/Script/ScriptSocketServer.swift)).
- **Key exchange.** The same typed-in sync key can authenticate a TLS connection:
  `sec_protocol_options_add_pre_shared_key` is in `SecProtocolOptions.h`. A short pairing code
  would need a protocol that resists guessing, which is more work and more risk.

**Conflict resolution** is the same as for the folder; a direct connection only changes the
transport. It could ask the other Mac for the missing entries instead of reading a whole file.

**Effort: L.** Discovery, connection, pairing, retries, a protocol with versions, the permission
and its refusal are all new, and all of it is reachable from the network.

### Option 3: CloudKit with a Developer ID

**Prerequisites**

- A Developer ID, which the project does not have (see "Installation" in the README).
- An entitlement. `CKContainer.h` requires the container to be listed in
  `com.apple.developer.icloud-container-identifiers`, and `CKError.h` has
  `CKErrorMissingEntitlement`. `bundle-app.sh` fails on purpose when a build carries an entitlement
  beyond the ones it names.
- An iCloud account on every Mac. `CKContainer.h`: "Access to the private database always requires
  an active iCloud account on the device." This contradicts the question.

**Security**

- **Key exchange.** `CKRecord.h` offers `encryptedValues`, encrypted on the device without a key
  exchange by the app. According to the header, the keys are available exclusively to the owner
  "when you enable Advanced Data Protection". Without it, only encryption by the app with a sync
  key of its own would reliably keep Apple out, and then the key exchange of option 1 is needed
  again.
- Copies that others build themselves could not use it unless they bring a container of their own,
  because the container belongs to the app that is entitled to it.

**Conflict resolution.** `CKError.h` reports that a record changed on the server; deciding what
wins stays with the app. The identities and deletion records of option 1 are needed here too.

**Effort: L.** Record model, change tracking, account states and a second build variant, plus the
Developer ID and its release process.

### "Hardware-anchored": Secure Enclave and attestation

| | App without a Developer ID or restricted entitlements | Evidence |
|---|---|---|
| Key in the Secure Enclave, its representation kept by the app | **Works** | Local check: a program signed ad hoc created a `SecureEnclave.P256.KeyAgreement` key, and a second process used it to open data sealed for it with HPKE |
| Binding of that key to the app | **No** | Local check: the second process was a program with another identifier and signature. It only needed the 284-byte representation of the key |
| Sync key itself in the Secure Enclave | **No** | `SecItem.h`: only 256-bit elliptic curve keys, generated inside; importing is not possible. The enclave can wrap the sync key, not hold it |
| "This device only" for an item in the login keychain | **No effect** | Local check on macOS 27.3, repeated by a test in [`KeychainDatabaseKeyStoreTests`](../Tests/ClipKnotCoreTests/KeychainDatabaseKeyStoreTests.swift): the item is stored without the attribute, and an invalid value is accepted as well. An item in a copied keychain file could be read with the password of that file, checked on the same Mac |
| Data protection keychain, which honours that attribute | **No** | Local check, ad hoc and self-signed: adding an item fails with -34018 (missing entitlement). With `keychain-access-groups`, macOS ends the program at launch because no provisioning profile matches |
| Attestation (App Attest) | **No, on any Mac** | `DCAppAttestService.h`: `supported` is false for an app running on a Mac. Local check: `isSupported` is `false`. The header makes no exception for a Developer ID |

ClipKnot therefore does without a device binding for the database key and the parked secrets. Using
the data protection keychain would take a provisioning profile from an Apple developer account.

What this means for each option:

- **Folder.** Each Mac can wrap its copy of the sync key with a key of its own Secure Enclave. A
  copied keychain file should then be useless on other hardware. It does not stop a program on the
  same Mac that gets hold of the wrapped key and the representation, and the sync key is in memory
  while it is used. This is a possible addition, not a condition.
- **Folder, without typing the key.** Each Mac could put the public key of its enclave key into the
  folder, and the first Mac could wrap the sync key for it. The user would have to compare a
  fingerprint on both screens, or the provider of the folder could insert a key of its own. That is
  about as much work for the user as typing the key once, with more code.
- **Bonjour.** Same as for the folder. The enclave key could also prove the identity of a paired
  Mac in the connection.
- **CloudKit.** Same wrapper, and only useful if the app encrypts itself. Attestation is no more
  available than in the other options.

With App Attest unavailable, no option can prove to one Mac that the other runs an unchanged
ClipKnot. The sync key proves only that the other side knows the key.

### Conflict resolution: what the existing merge does

[`BackupImporter`](../Sources/ClipKnotCore/Export/BackupImporter.swift) mostly adds what is missing.
Of the data covered here it changes stored data in one case: a copy that is new to this Mac can set
the pin and star of its entry and shows the entry again if it was deleted. An entry that is already
in a pasteboard keeps its shortcut. The importer matches clipboard copies by content hash and time,
notes by creation time and text, and pasteboards by name.

Together with "each Mac writes only its own file" this avoids write conflicts on the files, and
reading the same file twice in a row adds no data the second time. After a local change in between,
however, the second reading can undo that change. That is acceptable for a backup. As a sync that
runs again and again it has these gaps, confirmed by the local check unless marked "from the code":

| Data | Action on one Mac | Result after the files are exchanged |
|---|---|---|
| History | Delete an entry | Not deleted on the other Mac |
| History | Delete an entry, wait 30 days | It **comes back** on the Mac that deleted it, once maintenance has removed it for good. Until then it stays hidden |
| History | Delete an entry of which the other Mac has a newer copy | It comes back at once |
| History | Let a retention period expire | Expired entries come back from a Mac that keeps them longer. The next maintenance deletes them, the next sync adds them again |
| History | Pin or star an entry both Macs know | Not transferred, unless a new copy of the entry arrives with it. Removing the mark is never transferred (from the code) |
| Notes | Edit the text | The other Mac has both versions, and the old version comes back on the Mac that edited it |
| Notes | Change only the colour | Not transferred. The same holds for position and formatting (from the code) |
| Notes | Delete a note | It comes back |
| Pasteboards | Rename, or take an entry out | The old pasteboard comes back with its entry |
| Pasteboards | Change the shortcut of an entry that both Macs have in the same pasteboard | Not transferred: each Mac keeps its own shortcut (from the code) |
| Pasteboards | Remove the shortcut of such an entry | Not transferred: the other Mac keeps the shortcut (from the code) |
| Pasteboards | Give the same shortcut to different entries on both Macs | Each Mac keeps its own: a shortcut that another entry holds is refused (from the code) |
| Filters | Import the same file again | They are missing from `ExportDocument`. Their own import gives them new IDs and adds " (imported)" to the name. If a filter has a shortcut, the second import is refused as a whole |

Two more points that matter less for a manual import:

- [`DataTransferModel`](../Sources/ClipKnotUI/DataTransferModel.swift) asks the user before an
  import adds entries that the retention period would delete. A sync in the background has to skip
  such entries instead.
- `DataExporter` always writes everything, with images inside the JSON. A sync would transfer the
  whole history again after each change.

A sync therefore needs, independent of the transport:

1. **Stable identities.** The content hash is enough for history entries. Notes and pasteboards
   need a UUID. Filters have one that the merge must keep.
2. **Deletion records** with a time, for entries, notes, pasteboards, pasteboard members and
   filters. A deletion wins over everything older than it; a later copy brings an entry back, as on
   one Mac today. Deletions by a retention period are not recorded: they are a choice of that Mac.
   The record of an entry keeps a hash of the deleted text. A short text can be guessed from a plain
   hash, so it should be a hash keyed with the sync key.
3. **A time of change** for pin, star, pasteboard names, shortcuts and filters, so that the later
   change wins. Notes have `updated_at`, and the file carries it, but today's import drops it: an
   imported note gets its creation time as `updated_at`. The new merge has to write the value from
   the file as well, or an edited note looks older than it is on the other Mac.
4. **A rule for a note edited on both Macs** since the last exchange: keep both and say so, rather
   than lose text.

"The later one wins" depends on the clocks of the Macs. For one person with a few Macs that is
acceptable; the rule for notes covers the case where it would hurt most.

### Prototype sketch for the folder

Only a sketch to make the effort visible; nothing of it is implemented.

**Files.** One file per Mac and nothing else, named by a random ID so that it does not reveal the
name of the computer:

```text
<chosen folder>/ClipKnot Sync/
    3f0c…e1.clipknot-sync      written by Mac A, read by Mac B
    a94b…07.clipknot-sync      written by Mac B, read by Mac A
```

**Format.**

```text
header (readable, authenticated)
    magic "CKSYNC", format version, key ID, random salt (32 bytes)
body (AES-256-GCM)
    JSON: device ID, sequence number, written at,
          entries, notes, pasteboards, filters, deletions
```

- The key of each file is derived with HKDF-SHA256 from the sync key and the salt. A new salt for
  every write means that no key encrypts two different contents.
- The header and the file name are additional authenticated data, so the file of one Mac cannot be
  passed off as that of another.
- The key ID is random. It tells "wrong key" from "damaged file" without revealing the key.
- CryptoKit has all parts; no dependency is needed.
- The body is a type of its own, not a new version of `ExportDocument`, so the backup format stays
  as it is. The size limit and the version check follow `BackupImporter.read`.
- The size can be rounded up to steps to blur how much was copied.

**Key flow.**

```text
 Mac A                                             Mac B
 create sync key (32 random bytes)
 store it in the keychain
 show it as text with a checksum ──── user ─────▶  type it in, check the checksum
                                                   store it in the keychain
 HKDF(sync key, salt) ─▶ file key                  HKDF(sync key, salt) ─▶ file key
 encrypt own file ───▶ chosen folder ───▶          decrypt, check the sequence number, merge

 The database key of each Mac never leaves it.
```

**Flow.**

1. The user switches the sync on, chooses the folder and creates or types in the key.
2. After changes, at most every few minutes, the app writes its file under a temporary name and
   replaces the old one in a single step.
3. The app reads the files of the other Macs when they change. A file that is not downloaded, not
   complete or not authentic is skipped and tried again later; it never changes the database.
4. Each clipboard text passes the secret detector of the receiving Mac before it is stored.
5. Switching off stops both directions and offers to delete the Mac's own file and the key.

Images should be off at first. They make the file large and are not checked for secrets.

### Effect on the privacy statements

This report changes neither file. If an option is built, these statements of the
[README](../README.md) and [CONTRIBUTING](../CONTRIBUTING.md) are affected:

| Statement | Folder | Bonjour | CloudKit |
|---|---|---|---|
| Badge "network none" | Stays true for the app | Has to go or say that the local network is optional | Has to go |
| "Everything stays on your Mac. There is no cloud, no account and no AI at runtime." | Add: unless you switch on the sync, which puts an encrypted file into a folder you choose | Change: data goes to your other Macs when the sync is on | Change: "no cloud, no account" is no longer true when the sync is on |
| "Local only. ClipKnot makes no network connections and uses no AI model." | The second sentence stays true, "Local only" needs an exception: the provider of the folder transfers the file and sees its size and times | Change: connections in the local network while the sync is on | Change: connections to Apple while the sync is on |
| "Its key is stored in the macOS Keychain." (encrypted clipboard history) | Add the separate sync key | Same | Same if the app encrypts itself |
| "A deleted history entry is only hidden at first and is removed for good by the maintenance run after 30 days" | Change: a deletion record stays, other Macs delete only after the next exchange, and the provider may keep old encrypted versions | Change: same, without the provider | Change: same, with Apple as the provider |
| "Images are encrypted too, but not scanned for secrets." | Add: synchronised images leave the Mac | Same | Same |
| "Some passwords are not recognised." and "Stored entries are not scanned again." | Add: such entries are synchronised; secrets in notes, templates and names of pasteboards are not left out, and filters are not checked at all | Same | Same |
| Permissions table, Keychain: "Database key and parked secrets" | Add the sync key | Add the sync key and a row for local network access | Add the sync key if used |
| "there is no Apple Developer ID yet" (Installation) | No change | No change | Has to change first |
| CONTRIBUTING: "ClipKnot makes no network connections; changes must not add any." | No change | Needs an exception for this feature | Needs an exception for this feature |

"Parked secrets and secrets detected in the clipboard history or in snippets are never exported"
stays true for all options to the extent it is today, as long as the sync uses the same filter as
`DataExporter`.

## Recommendation

1. **Build the folder option, off by default, under two conditions.** The merge gets identities and
   deletion records before anything runs automatically, and the first task below confirms the open
   platform questions on two Macs. If the merge is considered too much work, the sync should be
   rejected rather than shipped with the existing import: deleted clipboard entries that return
   contradict what the README says about deleting.
2. **Defer Bonjour.** It needs the same merge, adds a listener in the network and ends "no network
   connections". It can be reconsidered once the merge exists, for people who want no third party.
3. **Reject CloudKit** as long as there is no Developer ID. Even with one it needs an iCloud account
   on every Mac.
4. **Do not promise "hardware-anchored".** Wrapping the sync key with the Secure Enclave is a
   possible addition; App Attest is not available.

What works today remains: export a backup, carry it over, import it. The backup file is not
encrypted, so it needs a transport the user trusts.

### Follow-up subtasks

| | Title | Goal | Depends on | Effort |
|---|---|---|---|---|
| 1 | Try the folder transport on two Macs | Answer the folder questions under "Not verified" for iCloud Drive and one other sync client, before anything is built on them | – | S |
| 2 | Stable identities and change times | Notes and pasteboards get a UUID; pin, star, names, shortcuts and filters get a time of change; schema migration | 1 | M |
| 3 | Deletion records | Record deletions by the user for all synchronised data, with a limit on how long they are kept; leave out deletions by a retention period | 2 | M |
| 4 | Sync document and merge | A type of its own with history, pasteboards, filters, notes and deletions, and a merge that closes the gaps in the table above, with tests on pairs of databases | 2, 3 | L |
| 5 | Encrypted container | Write and read the file format with CryptoKit; refuse wrong keys and damaged, renamed or old files | 1 | S |
| 6 | Sync key | Create, show, type in, store in the keychain, replace and delete the key; keep it out of the clipboard history | 5 | M |
| 7 | Folder reading and writing | Write the Mac's own file on a schedule, notice changes of the others, handle files that are missing or not downloaded | 4, 5, 6 | M |
| 8 | Settings and privacy texts | Switch (off by default), folder, key, state and errors in the settings; README and changelog as listed above | 7 | M |
| 9 | Optional: wrap the sync key with the Secure Enclave | A copied keychain file is useless on other hardware | 6 | S |
| 10 | Optional: images, snippets and templates | Extend the document once the size of the file and the missing secret checks are settled | 8 | M |

Task 1 is the decision point: if a chosen folder cannot be read and written reliably in the
background, the other tasks are dropped.

## Not verified

**Folder**

- That a self-signed app can read and write a folder in iCloud Drive in the background without
  repeated permission prompts, and that the permission survives a restart and an update.
- How a file that is not downloaded behaves when the app reads it, whether reading starts the
  download, and how long changes take to arrive.
- Whether iCloud Drive and other sync clients transfer a file that is replaced in one step intact,
  and whether they keep old versions.
- Size of the file and duration of export and merge for a real history.

**Secure Enclave, attestation and keychain**

- The Secure Enclave check ran with an ad hoc signature on one Mac with Apple silicon. Not tried
  for it: the self-signed release certificate, an Intel Mac, and that the representation of a key is
  useless on another Mac.
- A permanent Secure Enclave key in the keychain (`kSecAttrIsPermanent`) without entitlements.
  `SecItem.h` derives access groups from entitlements, which suggests that it needs one.
- That an item in a copied login keychain can be read on another Mac.
- Forms of attestation other than App Attest, for example for managed devices.
- A synchronizable keychain item (iCloud Keychain) as transport for the sync key from an app without
  entitlements. It would depend on iCloud and is not recommended either way.
- Whether another program can read the sync key from the keychain. The README leaves the same
  question open for a changed copy of the app.

**Bonjour**

- That an app that is self-signed and not sandboxed needs no entitlement to advertise a service and
  accept connections, which permission and firewall prompts macOS shows, and whether the consent
  survives an update.
- That the `Info.plist` keys named in `NSNetServices.h` are also required for Network.framework on
  macOS.
- That a TLS connection with a pre-shared key works between two Macs. Only the function in the
  header was checked.

**CloudKit**

- Which signing, provisioning profile and membership CloudKit needs outside the App Store.
