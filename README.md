# CDR Vault Manual

A Flutter (Android) companion to the Python desktop app
**Encrypted CDR & Backup Manager** (`~/workspace/encrypted_cdr_manager/`).

**This is the manual version.** Records enter the app ONLY when you
explicitly pick a CSV file yourself in the system file picker, or type a
single record into the Add Record form. The app:

- never reads the device's call history or any other phone data,
- declares **no Android permissions at all** (see the manifest),
- runs **no background tasks**,
- works fully offline.

## Features

1. **Manual CSV import** — pick a `.csv` whose header contains
   `caller_number, receiver_number, call_type, duration_seconds, timestamp`
   (any order, case-insensitive — the desktop schema). Valid rows are
   imported; bad rows are skipped and reported line-by-line.
2. **Add Record form** — caller, receiver, call type
   (Incoming / Outgoing / Missed), duration in seconds, and a timestamp
   with a date/time picker, validated in the desktop format
   `yyyy-MM-dd HH:mm:ss`.
3. **Local store** — SQLite table `call_logs` with exactly the five
   desktop columns plus the desktop's `idx_caller` / `idx_receiver`
   indexes.
4. **Dashboard** — Total Calls, Total Talk Time (minutes), Top Contacted
   Number, and a searchable list (number, type, or date text).
5. **Encrypted backup, desktop-compatible** — generates / imports a
   Fernet key (url-safe base64, 32 bytes — the desktop `.key` format),
   stored in secure storage on the device. One tap builds the SQLite
   file, Fernet-encrypts it, saves `manual_cdr_backup_<date>.crypt` in
   the app's documents/backups folder (the raw DB is deleted), and the
   backup can be shared via WhatsApp / Email / Drive from the share
   button. **Share the key separately from the .crypt file** — together
   they unlock everything (the app warns about this before every key
   export).
6. **Open a .crypt** — pick any `.crypt` made by this app OR by the
   desktop app, decrypt it with your key, view its records and stats,
   and optionally import them into the vault.

## Build & run (source delivery — no APK is included)

You need a machine with Flutter installed (SDK ≥ 3.22). This folder is
the *source overlay*, not a full generated project, so scaffold first:

```bash
# 1. Generate a fresh Flutter scaffold in a separate folder
flutter create cdr_vault_manual_build
cd cdr_vault_manual_build

# 2. Copy this project's files OVER the scaffold
#    (from the folder where you unpacked cdr_vault_manual.zip)
cp  <unpacked>/pubspec.yaml            pubspec.yaml
cp  <unpacked>/lib/main.dart           lib/main.dart
cp  <unpacked>/android/app/src/main/AndroidManifest.xml \
    android/app/src/main/AndroidManifest.xml
#    Optional: also copy analysis_options.yaml to the project root.

# 3. Fetch packages and run on a real Android phone (USB debugging on)
flutter pub get
flutter run

# 4. Or build an installable APK
flutter build apk --release
#    -> build/app/outputs/flutter-apk/app-release.apk
```

Notes:

- The app id / package name will be whatever `flutter create` generated
  in your scaffold (`com.example.cdr_vault_manual_build` by default);
  change it in the scaffold's `android/app/build.gradle` if you want
  your own before building a release APK.
- No signing setup is included; a debug-signed APK from
  `flutter build apk --debug` installs fine for personal use.

## Compatibility proof

The Fernet token is assembled **by hand** in `lib/main.dart`
(`FernetService`): `0x80 ‖ 8-byte big-endian timestamp ‖ 16-byte IV ‖
AES-128-CBC/PKCS7 ciphertext ‖ HMAC-SHA256`, signing key = first 16
bytes of the raw key, encryption key = last 16 bytes — byte-for-byte
the Python `cryptography` Fernet format the desktop app uses.

A cross-check script proves both directions against the desktop app's
own code (`CryptoManager` + `CDRDatabase`):

```bash
pip install cryptography pandas
python3 tools/verify_fernet_compat.py
# -> COMPATIBILITY PROOF PASSED (Dart-format .crypt <-> desktop Fernet)
```

Last run (on the build VM, this delivery): token version byte `0x80`
verified, desktop read back 3 rows with the exact desktop columns,
total duration 7.08 min, desktop→mobile direction also passed, and a
wrong key was correctly rejected by HMAC.

## Honest limits

- **Dart compile:** if a Flutter SDK is available where this source is
  delivered, `flutter analyze` is run in a scaffolded copy and the
  result is reported with the delivery; the delivered folder itself is
  source-only by design (see "Build & run").
- The CSV importer is deliberately strict about the five column names
  but lenient about extra columns (ignored) and row order.
- Timestamps are stored as text in the desktop format; imported files
  with a different timestamp format still import (the field is stored
  as-is), but sorting/searching works best with `yyyy-MM-dd HH:mm:ss`.
