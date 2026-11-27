"""
Cross-compatibility proof for CDR Vault Manual (Dart) <-> Desktop (Python).

This script mirrors, step for step, what FernetService in lib/main.dart
does in Dart (manual token assembly; AES-128-CBC/PKCS7 + HMAC-SHA256
primitives only), then:

  A) builds a SQLite DB with the EXACT SQL the Dart BackupService runs,
  B) encrypts it with the manual (Dart-equivalent) token builder,
  C) decrypts it with the DESKTOP app's own code path
     (CryptoManager.decrypt_to_bytes + CDRDatabase.sqlite_to_dataframe)
     and asserts rows/stats survive,
  D) reverse direction: encrypts with desktop Fernet, decrypts with a
     manual (Dart-equivalent) token parser, asserts byte equality.

Run:  python3 tools/verify_fernet_compat.py
Requires: cryptography, pandas (the desktop app's deps).
"""
import base64
import hashlib
import hmac as hmac_mod
import os
import sqlite3
import struct
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "encrypted_cdr_manager"))

from cryptography.hazmat.primitives import padding
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes

import main as desktop  # the desktop app module (main.py)

ROWS = [
    ("03001112233", "This Device", "Incoming", 125, "2026-11-25 10:15:00"),
    ("This Device", "03214445566", "Outgoing", 300, "2026-11-25 11:00:00"),
    ("03337778899", "This Device", "Missed", 0, "2026-11-26 09:05:30"),
]


def build_db_like_dart(path: str) -> bytes:
    """Same CREATE TABLE / indexes / inserts as the Dart CdrStore / BackupService."""
    if os.path.exists(path):
        os.remove(path)
    conn = sqlite3.connect(path)
    conn.execute('CREATE TABLE "call_logs" ('
                 '"caller_number" TEXT, "receiver_number" TEXT, '
                 '"call_type" TEXT, "duration_seconds" INTEGER, "timestamp" TEXT)')
    conn.execute('CREATE INDEX "idx_receiver" ON "call_logs" ("receiver_number")')
    conn.execute('CREATE INDEX "idx_caller" ON "call_logs" ("caller_number")')
    conn.executemany("INSERT INTO call_logs VALUES (?,?,?,?,?)", ROWS)
    conn.commit()
    conn.close()
    return Path(path).read_bytes()


# --- Dart-equivalent manual Fernet (mirrors FernetService) -----------------
def dart_style_encrypt(plain: bytes, key_b64: bytes) -> bytes:
    raw = base64.urlsafe_b64decode(key_b64)
    assert len(raw) == 32
    signing_key, enc_key = raw[:16], raw[16:]
    iv = os.urandom(16)
    padder = padding.PKCS7(128).padder()
    padded = padder.update(plain) + padder.finalize()
    enc = Cipher(algorithms.AES(enc_key), modes.CBC(iv)).encryptor()
    cipher = enc.update(padded) + enc.finalize()
    signed = b"\x80" + struct.pack(">Q", int(time.time())) + iv + cipher
    mac = hmac_mod.new(signing_key, signed, hashlib.sha256).digest()
    return base64.urlsafe_b64encode(signed + mac)  # .crypt file bytes


def dart_style_decrypt(crypt: bytes, key_b64: bytes) -> bytes:
    raw = base64.urlsafe_b64decode(key_b64)
    signing_key, enc_key = raw[:16], raw[16:]
    token = base64.urlsafe_b64decode(crypt.strip())
    assert token[0] == 0x80 and len(token) >= 73
    signed, mac = token[:-32], token[-32:]
    expected = hmac_mod.new(signing_key, signed, hashlib.sha256).digest()
    assert hmac_mod.compare_digest(expected, mac), "HMAC mismatch (wrong key?)"
    iv, cipher = token[9:25], token[25:-32]
    dec = Cipher(algorithms.AES(enc_key), modes.CBC(iv)).decryptor()
    padded = dec.update(cipher) + dec.finalize()
    unpadder = padding.PKCS7(128).unpadder()
    return unpadder.update(padded) + unpadder.finalize()


def main() -> None:
    tmp = tempfile.mkdtemp()
    key = desktop.CryptoManager.generate_key()

    db_bytes = build_db_like_dart(os.path.join(tmp, "manual.db"))

    # A+B -> C : Dart-style .crypt opened by the DESKTOP code path
    crypt = dart_style_encrypt(db_bytes, key)
    crypt_path = os.path.join(tmp, "manual_backup.crypt")
    Path(crypt_path).write_bytes(crypt)
    token = base64.urlsafe_b64decode(crypt)
    print(f"token version byte: 0x{token[0]:02x} (expect 0x80)")
    assert token[0] == 0x80

    raw = desktop.CryptoManager.decrypt_to_bytes(crypt_path, key)
    assert raw == db_bytes, "desktop decrypt != original DB bytes"
    dec_db = os.path.join(tmp, "decrypted.db")
    Path(dec_db).write_bytes(raw)
    df = desktop.CDRDatabase.sqlite_to_dataframe(dec_db)
    print(f"desktop read {len(df)} rows, columns={list(df.columns)}")
    assert list(df.columns) == desktop.REQUIRED_COLUMNS
    assert len(df) == 3
    assert int(df["duration_seconds"].sum()) == 425
    assert set(df["call_type"]) == {"Incoming", "Outgoing", "Missed"}
    print(f"total duration (desktop stat): {df['duration_seconds'].sum()/60:.2f} min")

    # D: desktop Fernet encrypt -> Dart-style decrypt
    crypt2 = desktop.Fernet(key).encrypt(db_bytes)
    assert dart_style_decrypt(crypt2, key) == db_bytes

    # Wrong key must fail in the Dart-style parser too
    try:
        dart_style_decrypt(crypt, desktop.CryptoManager.generate_key())
        raise AssertionError("wrong key was NOT rejected")
    except AssertionError as e:
        if "NOT rejected" in str(e):
            raise
        print("wrong key correctly rejected (HMAC)")

    print("COMPATIBILITY PROOF PASSED: Dart-format .crypt <-> desktop Fernet, both directions")


if __name__ == "__main__":
    main()
