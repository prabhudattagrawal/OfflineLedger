"""Local encrypted Parquet data engine for the native Ledger app."""

import base64
import json
import hashlib
import hmac
import math
import os
import re
import secrets
import shutil
import threading
import time
import uuid
import tempfile
import io
import zipfile
from datetime import date
from decimal import Decimal, InvalidOperation
from pathlib import Path
from tempfile import NamedTemporaryFile

import pyarrow as pa
import pyarrow.parquet as pq
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from datetime import datetime, timedelta, timezone


ROOT = Path(__file__).resolve().parent
KEY_DIR = Path(os.environ.get(
    "LEDGER_KEY_DIR", str(Path.home() / "Library" / "Application Support" / "Ledger")
)).expanduser()
DATA_DIR = Path(os.environ.get(
    "LEDGER_DATA_DIR", str(Path.home() / "Library" / "Mobile Documents" / "com~apple~CloudDocs" / "Ledger" / "Data")
)).expanduser()
LEGACY_DATA_DIR = Path(os.environ.get(
    "LEDGER_LEGACY_DATA_DIR", str(KEY_DIR / "Data")
)).expanduser()
PROFILES_FILE = DATA_DIR / "profiles.parquet"
PROFILE_DATA_DIR = DATA_DIR / "profiles"
KEY_WRAP_DIR = DATA_DIR / "keys"
DATA_KEY_FILE = KEY_DIR / "data.key"
BACKUP_DIR = Path(os.environ.get(
    "LEDGER_BACKUP_DIR", str(KEY_DIR / "Backups")
)).expanduser()
BACKUP_RETENTION_DAYS = 30
BACKUP_CHECK_INTERVAL_SECONDS = 60 * 60
CURRENT_SCHEMA_VERSION = 4
ENCRYPTED_MAGIC = b"LEDGER-ENC-1"
DATA_LOCK = threading.RLock()

PROFILE_SCHEMA = pa.schema([
    ("id", pa.string()),
    ("fullName", pa.string()),
    ("username", pa.string()),
    ("usernameKey", pa.string()),
    ("createdAt", pa.string()),
    ("passwordHash", pa.string()),
])
PASSWORD_ITERATIONS = 310000
KEY_WRAP_VERSION = 1
KEY_WRAP_ITERATIONS = PASSWORD_ITERATIONS
SESSION_SECONDS = 12 * 60 * 60
SESSIONS = {}
LOGIN_ATTEMPTS = {}
LOGIN_MAX_FAILURES = 5
LOGIN_WINDOW_SECONDS = 15 * 60
VALID_TRANSACTION_TYPES = {
    "income", "expense", "emi", "investment", "transfer", "refund", "adjustment"
}
MONEY = pa.decimal128(20, 2)

SCHEMAS = {
    "transactions": pa.schema([
        ("id", pa.string()),
        ("type", pa.string()),
        ("title", pa.string()),
        ("category", pa.string()),
        ("amount", MONEY),
        ("date", pa.date32()),
        ("note", pa.string()),
        ("loanId", pa.string()),
        ("accountId", pa.string()),
        ("transferToAccountId", pa.string()),
        ("transferId", pa.string()),
        ("relatedTransactionId", pa.string()),
        ("categoryId", pa.string()),
        ("currency", pa.string()),
        ("subcategory", pa.string()),
        ("payee", pa.string()),
        ("tags", pa.list_(pa.string())),
        ("paymentMethod", pa.string()),
        ("attachment", pa.string()),
        ("time", pa.string()),
        ("timezone", pa.string()),
        ("createdAt", pa.string()),
        ("updatedAt", pa.string()),
        ("source", pa.string()),
        ("deletedAt", pa.string()),
        ("principalAmount", MONEY),
        ("interestAmount", MONEY),
    ]),
    "accounts": pa.schema([
        ("id", pa.string()),
        ("name", pa.string()),
        ("type", pa.string()),
        ("currency", pa.string()),
        ("openingBalance", MONEY),
        ("openingDate", pa.date32()),
        ("includeInNetWorth", pa.bool_()),
        ("archived", pa.bool_()),
        ("sortOrder", pa.int64()),
    ]),
    "categories": pa.schema([
        ("id", pa.string()),
        ("name", pa.string()),
        ("type", pa.string()),
        ("archived", pa.bool_()),
        ("sortOrder", pa.int64()),
    ]),
    "categoryRules": pa.schema([
        ("id", pa.string()),
        ("pattern", pa.string()),
        ("matchType", pa.string()),
        ("categoryId", pa.string()),
        ("priority", pa.int64()),
        ("enabled", pa.bool_()),
    ]),
    "budgets": pa.schema([
        ("id", pa.string()),
        ("period", pa.string()),
        ("categoryId", pa.string()),
        ("amount", MONEY),
        ("rollover", pa.bool_()),
        ("alertThresholds", pa.list_(pa.int64())),
    ]),
    "emis": pa.schema([
        ("id", pa.string()),
        ("name", pa.string()),
        ("lender", pa.string()),
        ("emi", MONEY),
        ("balance", MONEY),
        ("dueDay", pa.int64()),
        ("rate", pa.float64()),
        ("original", MONEY),
        ("tenureMonths", pa.int64()),
        ("accountId", pa.string()),
    ]),
    "investments": pa.schema([
        ("id", pa.string()),
        ("type", pa.string()),
        ("title", pa.string()),
        ("name", pa.string()),
        ("category", pa.string()),
        ("kind", pa.string()),
        ("units", pa.float64()),
        ("cost", MONEY),
        ("value", MONEY),
        ("amount", MONEY),
        ("date", pa.date32()),
        ("updated", pa.string()),
        ("note", pa.string()),
        ("accountId", pa.string()),
        ("transferId", pa.string()),
    ]),
    "recurring": pa.schema([
        ("id", pa.string()),
        ("title", pa.string()),
        ("type", pa.string()),
        ("categoryId", pa.string()),
        ("accountId", pa.string()),
        ("amount", MONEY),
        ("frequency", pa.string()),
        ("interval", pa.int64()),
        ("dueDay", pa.int64()),
        ("startDate", pa.date32()),
        ("endDate", pa.date32()),
        ("enabled", pa.bool_()),
        ("lastPostedDate", pa.date32()),
        ("note", pa.string()),
    ]),
}




def bootstrap_storage():
    """Create the iCloud primary folder and copy the old local primary once."""
    try:
        DATA_DIR.mkdir(parents=True, exist_ok=True)
    except OSError as exc:
        raise RuntimeError(
            "iCloud Drive storage is unavailable. Turn on iCloud Drive for this Mac "
            "and allow OfflineLedger to access it."
        ) from exc
    try:
        BACKUP_DIR.mkdir(parents=True, exist_ok=True)
    except OSError:
        pass
    try:
        if DATA_DIR.resolve() == LEGACY_DATA_DIR.resolve():
            return
    except OSError:
        pass
    legacy_has_data = (
        (LEGACY_DATA_DIR / "profiles.parquet").exists()
        or any(LEGACY_DATA_DIR.glob("*.parquet"))
        or (LEGACY_DATA_DIR / "profiles").is_dir()
    )
    if not legacy_has_data or not LEGACY_DATA_DIR.is_dir():
        return
    try:
        names = os.listdir(DATA_DIR)
    except OSError:
        names = []
    primary_has_data = (
        PROFILES_FILE.exists()
        or PROFILE_DATA_DIR.exists()
        or any(name.startswith("profiles") and ".parquet" in name for name in names)
    )
    if not primary_has_data:
        # Keep the old local copy for recovery; iCloud Drive becomes the primary copy.
        shutil.copytree(LEGACY_DATA_DIR, DATA_DIR, dirs_exist_ok=True)


def atomic_write(path, table, prefix):
    path.parent.mkdir(parents=True, exist_ok=True)
    with NamedTemporaryFile(dir=str(path.parent), prefix=prefix + "-", suffix=".tmp", delete=False) as tmp:
        temp_path = Path(tmp.name)
    try:
        pq.write_table(table, temp_path, compression="zstd")
        parquet_data = temp_path.read_bytes()
        nonce = secrets.token_bytes(12)
        encrypted = ENCRYPTED_MAGIC + nonce + AESGCM(require_local_data_key()).encrypt(
            nonce, parquet_data, str(path.name).encode()
        )
        temp_path.write_bytes(encrypted)
        os.replace(str(temp_path), str(path))
    finally:
        if temp_path.exists():
            temp_path.unlink()


def local_data_key():
    if not DATA_KEY_FILE.exists():
        return None
    os.chmod(DATA_KEY_FILE, 0o600)
    key = DATA_KEY_FILE.read_bytes()
    if len(key) != 32:
        raise RuntimeError("Ledger encryption key is missing or invalid; refusing to overwrite it.")
    return key


def save_local_data_key(key):
    if len(key) != 32:
        raise RuntimeError("Ledger encryption key is invalid; refusing to save it.")
    KEY_DIR.mkdir(parents=True, exist_ok=True)
    try:
        os.chmod(KEY_DIR, 0o700)
    except OSError:
        pass
    with NamedTemporaryFile(dir=str(KEY_DIR), prefix="data-key-", delete=False) as tmp:
        tmp.write(key)
        temp = Path(tmp.name)
    try:
        os.chmod(temp, 0o600)
        os.replace(temp, DATA_KEY_FILE)
    finally:
        temp.unlink(missing_ok=True)
    os.chmod(DATA_KEY_FILE, 0o600)
    return key


def require_local_data_key():
    key = local_data_key()
    if key is None:
        raise RuntimeError(
            "Ledger encryption key is missing on this Mac. Sign in with your profile "
            "username and password to unlock iCloud Drive data."
        )
    return key


def data_key():
    key = local_data_key()
    if key is not None:
        return key
    for path in DATA_DIR.rglob("*.parquet"):
        try:
            with path.open("rb") as handle:
                if handle.read(len(ENCRYPTED_MAGIC)) == ENCRYPTED_MAGIC:
                    raise RuntimeError(
                        "Ledger encryption key is missing on this Mac. Sign in with your "
                        "profile username and password to unlock iCloud Drive data."
                    )
        except OSError:
            continue
    return save_local_data_key(secrets.token_bytes(32))


def _key_wrap_aad(profile_id):
    return ("offlineledger-key-v1:" + profile_id).encode("utf-8")


def _password_kek(password, salt, iterations):
    return hashlib.pbkdf2_hmac(
        "sha256", password.encode("utf-8"), salt, iterations, dklen=32
    )


def _key_wrapper_filename(username_key):
    if not re.fullmatch(r"[a-z0-9_-]{2,20}", username_key):
        raise ValueError("Invalid profile key.")
    return hashlib.sha256(username_key.encode("utf-8")).hexdigest() + ".json"


def key_wrapper_path(profile):
    username_key = str(profile.get("usernameKey") or "")
    return KEY_WRAP_DIR / _key_wrapper_filename(username_key)


def write_key_wrapper(profile, password, key=None):
    if not password:
        raise ValueError("A profile password is required to share the encryption key.")
    key = key or require_local_data_key()
    profile_id = str(profile["id"])
    salt = secrets.token_bytes(16)
    nonce = secrets.token_bytes(12)
    ciphertext = AESGCM(_password_kek(password, salt, KEY_WRAP_ITERATIONS)).encrypt(
        nonce, key, _key_wrap_aad(profile_id)
    )
    payload = {
        "version": KEY_WRAP_VERSION,
        "profileId": profile_id,
        "iterations": KEY_WRAP_ITERATIONS,
        "salt": base64.b64encode(salt).decode("ascii"),
        "nonce": base64.b64encode(nonce).decode("ascii"),
        "ciphertext": base64.b64encode(ciphertext).decode("ascii"),
    }
    path = key_wrapper_path(profile)
    path.parent.mkdir(parents=True, exist_ok=True)
    with NamedTemporaryFile(
        dir=str(path.parent), prefix=".key-", suffix=".tmp", mode="w",
        encoding="utf-8", delete=False
    ) as tmp:
        json.dump(payload, tmp, separators=(",", ":"), sort_keys=True)
        temp = Path(tmp.name)
    try:
        os.chmod(temp, 0o600)
        os.replace(temp, path)
    finally:
        temp.unlink(missing_ok=True)


def read_key_wrapper(path):
    try:
        payload = json.loads(path.read_text("utf-8"))
    except (OSError, ValueError) as exc:
        raise RuntimeError("The shared iCloud key file is unreadable.") from exc
    if not isinstance(payload, dict) or payload.get("version") != KEY_WRAP_VERSION:
        raise RuntimeError("The shared iCloud key file uses an unsupported format.")
    profile_id = payload.get("profileId")
    iterations = payload.get("iterations")
    if (
        not isinstance(profile_id, str)
        or not re.fullmatch(r"[0-9a-f-]{36}", profile_id)
        or isinstance(iterations, bool)
        or not isinstance(iterations, int)
        or not 100_000 <= iterations <= 5_000_000
    ):
        raise RuntimeError("The shared iCloud key file is invalid.")
    try:
        salt = base64.b64decode(str(payload.get("salt", "")).encode("ascii"), validate=True)
        nonce = base64.b64decode(str(payload.get("nonce", "")).encode("ascii"), validate=True)
        ciphertext = base64.b64decode(
            str(payload.get("ciphertext", "")).encode("ascii"), validate=True
        )
    except (ValueError, UnicodeEncodeError) as exc:
        raise RuntimeError("The shared iCloud key file is invalid.") from exc
    if len(salt) != 16 or len(nonce) != 12 or len(ciphertext) < 48:
        raise RuntimeError("The shared iCloud key file is invalid.")
    return profile_id, iterations, salt, nonce, ciphertext


def decrypt_key_wrapper(path, password):
    if not password:
        raise PermissionError(
            "Enter this profile's password to unlock iCloud Drive data on this Mac."
        )
    profile_id, iterations, salt, nonce, ciphertext = read_key_wrapper(path)
    try:
        key = AESGCM(_password_kek(password, salt, iterations)).decrypt(
            nonce, ciphertext, _key_wrap_aad(profile_id)
        )
    except Exception as exc:
        raise PermissionError("Username or password is incorrect.") from exc
    if len(key) != 32:
        raise RuntimeError("The shared iCloud key file is invalid.")
    return profile_id, key


def ensure_key_wrapper(profile, password):
    if not password:
        return False
    key = require_local_data_key()
    path = key_wrapper_path(profile)
    if path.is_file():
        try:
            profile_id, wrapped_key = decrypt_key_wrapper(path, password)
            if profile_id == str(profile["id"]) and hmac.compare_digest(wrapped_key, key):
                return False
        except (PermissionError, RuntimeError):
            pass
    write_key_wrapper(profile, password, key)
    return True


def remove_key_wrapper(profile):
    key_wrapper_path(profile).unlink(missing_ok=True)


def unlock_shared_key(username_key, password):
    try:
        wrapper_name = _key_wrapper_filename(username_key)
    except ValueError:
        raise PermissionError("Username or password is incorrect.")
    path = KEY_WRAP_DIR / wrapper_name
    if not path.is_file():
        raise PermissionError(
            "This profile cannot be unlocked on this Mac. Sign in on the Mac that "
            "created it once with its profile password, then try again."
        )
    profile_id, key = decrypt_key_wrapper(path, password)
    save_local_data_key(key)
    try:
        profiles = read_profiles()
    except Exception as exc:
        DATA_KEY_FILE.unlink(missing_ok=True)
        raise RuntimeError(
            "The shared iCloud key does not match the ledger data in iCloud Drive."
        ) from exc
    profile = next(
        (
            item for item in profiles
            if item["id"] == profile_id and item.get("usernameKey") == username_key
        ),
        None,
    )
    if not profile:
        DATA_KEY_FILE.unlink(missing_ok=True)
        raise PermissionError("Username or password is incorrect.")
    return profile


def authenticate_profile(username, password):
    username = str(username or "").strip()
    password = str(password or "")
    if local_data_key() is None and PROFILES_FILE.exists():
        unlock_shared_key(username.lower(), password)
    profile = find_profile(username)
    if not profile:
        raise PermissionError("Username or password is incorrect.")
    stored_hash = profile.get("passwordHash") or ""
    if stored_hash and not password_matches(password, stored_hash):
        raise PermissionError("Password is incorrect.")
    if not stored_hash and password:
        raise PermissionError("This profile has no password. Leave it blank.")
    if stored_hash:
        ensure_key_wrapper(profile, password)
    return profile


def read_parquet(path):
    raw = path.read_bytes()
    if raw.startswith(ENCRYPTED_MAGIC):
        nonce_start = len(ENCRYPTED_MAGIC)
        nonce = raw[nonce_start:nonce_start + 12]
        try:
            raw = AESGCM(require_local_data_key()).decrypt(
                nonce, raw[nonce_start + 12:], path.name.encode()
            )
        except Exception as exc:
            raise RuntimeError(
                "Could not decrypt ledger data. The encryption key on this Mac does "
                "not match the data in iCloud Drive."
            ) from exc
        return pq.read_table(pa.BufferReader(raw))
    # Compatibility with old, unencrypted Parquet files. The next save encrypts them.
    return pq.read_table(path)


def encrypt_existing_parquet():
    data_key()
    for path in DATA_DIR.rglob("*.parquet"):
        if path.is_symlink():
            continue
        raw = path.read_bytes()
        if raw.startswith(ENCRYPTED_MAGIC):
            continue
        table = pq.read_table(path)
        atomic_write(path, table, path.stem)




def read_profiles():
    if not PROFILES_FILE.exists():
        return []
    return read_parquet(PROFILES_FILE).to_pylist()


def write_profiles(profiles):
    table = pa.Table.from_pylist(profiles, schema=PROFILE_SCHEMA)
    atomic_write(PROFILES_FILE, table, "profiles")


def find_profile(username):
    key = (username or "").strip().lower()
    return next((p for p in read_profiles() if p["usernameKey"] == key), None)


def password_hash(password, salt=None):
    salt = salt or secrets.token_bytes(16)
    digest = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), salt, PASSWORD_ITERATIONS)
    return "pbkdf2_sha256${}${}${}".format(PASSWORD_ITERATIONS, salt.hex(), digest.hex())


def password_matches(password, stored):
    try:
        algorithm, iterations, salt_hex, expected = stored.split("$", 3)
        if algorithm != "pbkdf2_sha256":
            return False
        actual = hashlib.pbkdf2_hmac(
            "sha256", password.encode("utf-8"), bytes.fromhex(salt_hex), int(iterations)
        ).hex()
        return hmac.compare_digest(actual, expected)
    except (ValueError, TypeError):
        return False


def safe_profile_dir(profile):
    # Only UUID directory names read from the local profile index are accepted.
    profile_id = str(uuid.UUID(profile["id"]))
    return PROFILE_DATA_DIR / profile_id


def profile_path(profile, name):
    root = safe_profile_dir(profile)
    manifest = root / "current.json"
    if manifest.exists():
        generation = json.loads(manifest.read_text("utf-8"))["generation"]
        if not re.fullmatch(r"[0-9a-f-]{36}", generation):
            raise ValueError("Invalid profile snapshot manifest.")
        return root / "snapshots" / generation / (name + ".parquet")
    return root / (name + ".parquet")


def snapshot_generation(profile):
    pointer = safe_profile_dir(profile) / "current.json"
    if not pointer.exists():
        return ""
    generation = json.loads(pointer.read_text("utf-8")).get("generation", "")
    if not isinstance(generation, str) or not re.fullmatch(r"[0-9a-f-]{36}", generation):
        raise ValueError("Invalid profile snapshot manifest.")
    return generation


def snapshot_schema_version(profile):
    pointer = safe_profile_dir(profile) / "current.json"
    if not pointer.exists():
        return 0
    value = json.loads(pointer.read_text("utf-8")).get("schemaVersion", 1)
    if not isinstance(value, int) or value < 1 or value > CURRENT_SCHEMA_VERSION:
        raise ValueError("Unsupported profile schema version.")
    return value


def write_snapshot(profile, normalized):
    root = safe_profile_dir(profile)
    snapshots = root / "snapshots"
    snapshots.mkdir(parents=True, exist_ok=True)
    generation = str(uuid.uuid4())
    staging = Path(tempfile.mkdtemp(prefix=".pending-", dir=str(snapshots)))
    try:
        for name, records in normalized.items():
            table = pa.Table.from_pylist(records, schema=SCHEMAS[name])
            atomic_write(staging / (name + ".parquet"), table, name)
        final = snapshots / generation
        os.replace(staging, final)
        pointer = root / "current.json"
        with NamedTemporaryFile(dir=str(root), prefix="current-", suffix=".tmp", mode="w", encoding="utf-8", delete=False) as tmp:
            json.dump({
                "generation": generation,
                "schemaVersion": CURRENT_SCHEMA_VERSION,
            }, tmp)
            temp_pointer = Path(tmp.name)
        try:
            os.replace(temp_pointer, pointer)
        finally:
            temp_pointer.unlink(missing_ok=True)
        backup_current_snapshot(profile)
        for name in SCHEMAS:
            legacy = root / (name + ".parquet")
            if legacy.exists():
                old_records = read_parquet(legacy).to_pylist()
                for row in old_records:
                    for field, value in list(row.items()):
                        if isinstance(value, date):
                            row[field] = value.isoformat()
                atomic_write(legacy, pa.Table.from_pylist(
                    normalize_records(name, old_records), schema=SCHEMAS[name]
                ), name)
    finally:
        if staging.exists():
            shutil.rmtree(staging)


def backup_current_snapshot(profile, backup_name=None):
    """Copy encrypted current records to the configured off-device backup root."""
    if BACKUP_DIR is None:
        return False
    root = safe_profile_dir(profile)
    source_generation = snapshot_generation(profile)
    if not source_generation:
        return False
    source = root / "snapshots" / source_generation
    if not source.is_dir():
        return False
    profile_backups = BACKUP_DIR / profile["id"]
    profile_backups.mkdir(parents=True, exist_ok=True)
    backup_name = backup_name or date.today().isoformat()
    if not re.fullmatch(
        r"\d{4}-\d{2}-\d{2}|pre-import-\d{4}-\d{2}-\d{2}-\d{6}-[0-9a-f]{8}",
        backup_name,
    ):
        raise ValueError("Invalid backup name.")
    staging = Path(tempfile.mkdtemp(prefix=".pending-", dir=str(profile_backups)))
    destination = profile_backups / backup_name
    previous = None
    try:
        for name in SCHEMAS:
            shutil.copy2(source / (name + ".parquet"), staging / (name + ".parquet"))
        shutil.copy2(root / "current.json", staging / "current.json")
        if PROFILES_FILE.exists():
            shutil.copy2(PROFILES_FILE, staging / "profiles.parquet")
        if destination.exists():
            previous = profile_backups / (".previous-" + uuid.uuid4().hex)
            os.replace(destination, previous)
        try:
            os.replace(staging, destination)
        except Exception:
            if previous and previous.exists() and not destination.exists():
                os.replace(previous, destination)
            raise
        if previous and previous.exists():
            shutil.rmtree(previous)
        cutoff = date.today() - timedelta(days=BACKUP_RETENTION_DAYS)
        for candidate in profile_backups.iterdir():
            match = re.fullmatch(
                r"(?:pre-import-)?(\d{4}-\d{2}-\d{2})(?:-\d{6}-[0-9a-f]{8})?",
                candidate.name,
            )
            if not match or not candidate.is_dir() or candidate.is_symlink():
                continue
            try:
                backup_date = date.fromisoformat(match.group(1))
            except ValueError:
                continue
            if backup_date < cutoff:
                shutil.rmtree(candidate)
        return True
    finally:
        if staging.exists():
            shutil.rmtree(staging)


def backup_snapshot_complete(directory, expected_generation=None):
    if not (
        (directory / "current.json").is_file()
        and all((directory / (name + ".parquet")).is_file() for name in SCHEMAS)
    ):
        return False
    if expected_generation is None:
        return True
    try:
        manifest = json.loads((directory / "current.json").read_text("utf-8"))
    except (OSError, ValueError):
        return False
    return manifest.get("generation") == expected_generation


def backup_due_profiles(today=None):
    """Create today's encrypted backup for profiles without a complete one."""
    if BACKUP_DIR is None:
        return 0
    backup_name = (today or date.today()).isoformat()
    created = 0
    with DATA_LOCK:
        for profile in read_profiles():
            destination = BACKUP_DIR / profile["id"] / backup_name
            current_generation = snapshot_generation(profile)
            if backup_snapshot_complete(destination, current_generation):
                continue
            if backup_current_snapshot(profile, backup_name):
                created += 1
    return created


def daily_backup_worker():
    while True:
        try:
            created = backup_due_profiles()
            if created:
                print("Ledger daily backup created for {} profile(s).".format(created))
        except Exception as exc:
            print("Ledger daily backup failed ({}).".format(type(exc).__name__))
        time.sleep(BACKUP_CHECK_INTERVAL_SECONDS)


def start_daily_backup_worker():
    if BACKUP_DIR is None:
        return None
    worker = threading.Thread(
        target=daily_backup_worker,
        name="ledger-daily-backup",
        daemon=True,
    )
    worker.start()
    print("Ledger daily backup worker started (hourly checks).")
    return worker


def backup_pre_import_snapshot(profile):
    """Preserve current encrypted records before an import replaces tables."""
    if not snapshot_generation(profile):
        return False
    backup_name = "pre-import-{}-{}-{}".format(
        date.today().isoformat(),
        datetime.now().strftime("%H%M%S"),
        uuid.uuid4().hex[:8],
    )
    return backup_current_snapshot(profile, backup_name)


def read_records(profile, name):
    path = profile_path(profile, name)
    if not path.exists():
        return []
    records = read_parquet(path).to_pylist()
    for record in records:
        for key, value in list(record.items()):
            if isinstance(value, date):
                record[key] = value.isoformat()
            elif isinstance(value, Decimal):
                # The browser API remains numeric while Parquet retains exact decimals.
                record[key] = float(value)
    return records


def money_value(value, field_name):
    if isinstance(value, bool):
        raise ValueError("{} must be numeric.".format(field_name))
    try:
        amount = Decimal(str(value))
    except (InvalidOperation, ValueError):
        raise ValueError("{} must be numeric.".format(field_name))
    if not amount.is_finite():
        raise ValueError("{} must be a finite number.".format(field_name))
    cents = amount * 100
    if cents != cents.to_integral_value():
        raise ValueError("{} cannot have more than two decimal places.".format(field_name))
    if amount.adjusted() > 17:
        raise ValueError("{} is too large.".format(field_name))
    return amount.quantize(Decimal("0.01"))


def normalize_records(name, records):
    if not isinstance(records, list):
        raise ValueError("{} must be a list".format(name))
    normalized = []
    schema = SCHEMAS[name]
    for source in records:
        if not isinstance(source, dict):
            raise ValueError("Each {} row must be an object.".format(name))
        record_id = source.get("id")
        if not isinstance(record_id, str) or not re.fullmatch(r"[A-Za-z0-9_-]{1,80}", record_id):
            raise ValueError("Each row must have a valid id.")
        if name == "transactions" and (
            not isinstance(source.get("type"), str)
            or source.get("type") not in VALID_TRANSACTION_TYPES
        ):
            raise ValueError("Transaction type is invalid.")
        if name == "accounts":
            if not source.get("openingDate"):
                raise ValueError("Account opening date is required.")
            if source.get("openingBalance") is None:
                raise ValueError("Account opening balance is required.")
            if not isinstance(source.get("includeInNetWorth"), bool) or not isinstance(source.get("archived"), bool):
                raise ValueError("Account inclusion and archive flags must be true or false.")
            if source.get("type") not in {
                "cash", "savings", "current", "credit-card", "wallet",
                "investment", "loan", "custom",
            }:
                raise ValueError("Account type is invalid.")
            if not re.fullmatch(r"[A-Z]{3}", str(source.get("currency", ""))):
                raise ValueError("Account currency must be a three-letter uppercase code.")
            if not str(source.get("name", "")).strip():
                raise ValueError("Account name is required.")
        if name == "categories":
            if not str(source.get("name", "")).strip():
                raise ValueError("Category name is required.")
            if source.get("type") not in {"income", "expense", "investment"}:
                raise ValueError("Category type is invalid.")
        if name == "categoryRules":
            if source.get("matchType") not in {"contains", "startsWith", "regex"}:
                raise ValueError("Category rule match type is invalid.")
            pattern = source.get("pattern")
            if not isinstance(pattern, str) or not pattern.strip() or len(pattern) > 200:
                raise ValueError("Category rule pattern is required and limited to 200 characters.")
            if source.get("matchType") == "regex":
                try:
                    re.compile(pattern, re.IGNORECASE)
                except re.error:
                    raise ValueError("Category rule regular expression is invalid.")
        if name == "budgets":
            period = source.get("period")
            if (
                not isinstance(period, str)
                or not re.fullmatch(r"\d{4}-\d{2}", period)
                or not 1 <= int(period[5:]) <= 12
            ):
                raise ValueError("Budget period must use YYYY-MM.")
            if source.get("amount") is None or float(source["amount"]) <= 0:
                raise ValueError("Budget amount must be greater than zero.")
        if name == "recurring":
            if source.get("type") not in {"expense", "income", "emi", "investment"}:
                raise ValueError("Recurring item type is invalid.")
            if source.get("frequency") not in {"monthly", "weekly", "yearly"}:
                raise ValueError("Recurring frequency is invalid.")
            interval = source.get("interval")
            if isinstance(interval, bool) or not isinstance(interval, int) or not 1 <= interval <= 52:
                raise ValueError("Recurring interval must be between 1 and 52.")
            if source.get("amount") is None or float(source["amount"]) <= 0:
                raise ValueError("Recurring amount must be greater than zero.")
            if not source.get("startDate"):
                raise ValueError("Recurring start date is required.")
            if not isinstance(source.get("enabled"), bool):
                raise ValueError("Recurring enabled flag must be true or false.")
            if source.get("frequency") == "monthly":
                due_day = source.get("dueDay")
                if isinstance(due_day, bool) or not isinstance(due_day, int) or not 1 <= due_day <= 31:
                    raise ValueError("Recurring due day must be between 1 and 31.")
            start = str(source.get("startDate"))[:10]
            end = str(source.get("endDate"))[:10] if source.get("endDate") else ""
            if end and end < start:
                raise ValueError("Recurring end date cannot be before its start date.")
        row = {field.name: source.get(field.name) for field in schema}
        if name == "transactions" and not row.get("date"):
            raise ValueError("Transaction date is required.")
        for field in schema:
            value = row[field.name]
            if value is None:
                continue
            if pa.types.is_boolean(field.type):
                if not isinstance(value, bool):
                    raise ValueError("{} must be true or false.".format(field.name))
            elif pa.types.is_list(field.type):
                child_type = field.type.value_type
                if not isinstance(value, list):
                    raise ValueError("{} must be a list.".format(field.name))
                if pa.types.is_string(child_type) and not all(isinstance(item, str) for item in value):
                    raise ValueError("{} must be a list of text values.".format(field.name))
                if pa.types.is_integer(child_type) and not all(isinstance(item, int) and not isinstance(item, bool) for item in value):
                    raise ValueError("{} must be a list of whole numbers.".format(field.name))
            elif pa.types.is_string(field.type):
                if not isinstance(value, str):
                    raise ValueError("{} must be text.".format(field.name))
                if len(value) > 2000:
                    raise ValueError("{} is too long.".format(field.name))
            elif pa.types.is_decimal(field.type):
                amount = money_value(value, field.name)
                signed_adjustment = (
                    name == "transactions" and field.name == "amount"
                    and source.get("type") == "adjustment"
                )
                if amount < 0 and not (
                    name == "accounts" and field.name == "openingBalance"
                ) and not signed_adjustment:
                    raise ValueError("{} cannot be negative.".format(field.name))
                row[field.name] = amount
            elif pa.types.is_floating(field.type) or pa.types.is_integer(field.type):
                if isinstance(value, bool):
                    raise ValueError("{} must be numeric.".format(field.name))
                try:
                    number = float(value)
                except (TypeError, ValueError):
                    raise ValueError("{} must be numeric.".format(field.name))
                if not math.isfinite(number):
                    raise ValueError("{} must be a finite number.".format(field.name))
                signed_adjustment = (
                    name == "transactions" and field.name == "amount"
                    and source.get("type") == "adjustment"
                )
                if number < 0 and not (name == "accounts" and field.name == "openingBalance") and not signed_adjustment:
                    raise ValueError("{} cannot be negative.".format(field.name))
                if name == "emis" and field.name == "dueDay" and not 1 <= number <= 31:
                    raise ValueError("Due day must be between 1 and 31.")
                row[field.name] = int(number) if pa.types.is_integer(field.type) else number
            elif field.type == pa.date32():
                if isinstance(value, date):
                    row[field.name] = value
                    continue
                if not isinstance(value, str):
                    raise ValueError("{} must be an ISO date.".format(field.name))
                try:
                    row[field.name] = date.fromisoformat(value)
                except ValueError:
                    raise ValueError("{} must be an ISO date.".format(field.name))
        if name == "accounts":
            row["name"] = str(row["name"]).strip()
        if name == "categories":
            row["name"] = str(row["name"]).strip()
        normalized.append(row)
    return normalized


def validate_state_integrity(state):
    accounts = state["accounts"]
    account_by_id = {}
    for account in accounts:
        if account["id"] in account_by_id:
            raise ValueError("Account IDs must be unique.")
        account_by_id[account["id"]] = account
    seen = {}
    for name, rows in state.items():
        ids = [row["id"] for row in rows]
        if len(ids) != len(set(ids)):
            raise ValueError("{} IDs must be unique.".format(name.capitalize()))
        seen[name] = set(ids)
    category_by_id = {}
    category_names = set()
    for category in state["categories"]:
        if category["id"] in category_by_id:
            raise ValueError("Category IDs must be unique.")
        key = (category["type"], category["name"].strip().casefold())
        if key in category_names:
            raise ValueError("Category names must be unique within each type.")
        category_names.add(key)
        category_by_id[category["id"]] = category
    transaction_by_id = {row["id"]: row for row in state["transactions"]}
    refund_totals = {}
    for transaction in state["transactions"]:
        account_id = transaction.get("accountId")
        if not account_id or account_id not in account_by_id:
            raise ValueError("Every transaction must reference an existing account.")
        account = account_by_id[account_id]
        if transaction.get("currency") != account["currency"]:
            raise ValueError("Transaction currency must match its account currency.")
        txn_type = transaction["type"]
        if txn_type == "adjustment":
            if transaction["amount"] == 0:
                raise ValueError("Adjustment amount cannot be zero.")
        elif transaction["amount"] <= 0:
            raise ValueError("Transaction amount must be greater than zero.")
        txn_date = transaction.get("date")
        if txn_date and not (date(1900, 1, 1) <= txn_date <= date(2100, 12, 31)):
            raise ValueError("Transaction date is outside the supported range.")
        category_id = transaction.get("categoryId")
        expected_category_type = (
            "income" if txn_type == "income"
            else "investment" if txn_type == "investment"
            else "expense" if txn_type in {"expense", "emi", "refund"}
            else None
        )
        if expected_category_type:
            category = category_by_id.get(category_id)
            if not category or category["type"] != expected_category_type:
                raise ValueError("Transaction category is missing or has the wrong type.")
        if txn_type == "transfer":
            destination_id = transaction.get("transferToAccountId")
            destination = account_by_id.get(destination_id)
            if not destination or destination_id == account_id:
                raise ValueError("Transfer must have two different existing accounts.")
            if destination["currency"] != account["currency"] or transaction["currency"] != destination["currency"]:
                raise ValueError("Transfers require matching account currencies.")
            if transaction["amount"] <= 0:
                raise ValueError("Transfer amount must be greater than zero.")
        elif transaction.get("transferToAccountId"):
            raise ValueError("Only transfer transactions may have a destination account.")
        transfer_id = transaction.get("transferId")
        if transfer_id:
            transfer = transaction_by_id.get(transfer_id)
            if not transfer or transfer["type"] != "transfer":
                raise ValueError("Transfer fee must reference an existing transfer.")
            if transaction["type"] != "expense" or transaction["accountId"] != transfer["accountId"]:
                raise ValueError("Transfer fee must be an expense from the source account.")
        related_id = transaction.get("relatedTransactionId")
        if txn_type == "refund":
            original = transaction_by_id.get(related_id)
            if not original or original["type"] not in {"expense", "emi"}:
                raise ValueError("Refund must reference an existing expense.")
            if original["accountId"] != account_id:
                raise ValueError("Refund must be credited to the original account.")
            if transaction.get("categoryId") != original.get("categoryId"):
                raise ValueError("Refund category must match the original expense.")
            refund_totals[related_id] = refund_totals.get(related_id, Decimal("0")) + transaction["amount"]
        elif related_id:
            raise ValueError("Only refund transactions may reference an original transaction.")
        loan_id = transaction.get("loanId")
        if loan_id and loan_id not in seen["emis"]:
            raise ValueError("Transaction references a loan that does not exist.")
        principal = transaction.get("principalAmount")
        interest = transaction.get("interestAmount")
        if principal is not None or interest is not None:
            if txn_type != "emi":
                raise ValueError("Only EMI transactions may include principal and interest amounts.")
            if principal is None or interest is None:
                raise ValueError("EMI transactions must include both principal and interest amounts.")
            if principal < 0 or interest < 0:
                raise ValueError("EMI principal and interest cannot be negative.")
            if principal + interest != transaction["amount"]:
                raise ValueError("EMI principal and interest must add up to the payment amount.")
    for original_id, refunded in refund_totals.items():
        if refunded > transaction_by_id[original_id]["amount"]:
            raise ValueError("Total refunds cannot exceed the original transaction amount.")
    for rule in state["categoryRules"]:
        category = category_by_id.get(rule.get("categoryId"))
        if not category:
            raise ValueError("Category rule references a category that does not exist.")
    budget_keys = set()
    for budget in state["budgets"]:
        category_id = budget.get("categoryId")
        if category_id and (
            category_id not in category_by_id or category_by_id[category_id]["type"] != "expense"
        ):
            raise ValueError("Budget references a category that does not exist.")
        key = (budget["period"], category_id or "")
        if key in budget_keys:
            raise ValueError("Only one budget per category and month is allowed.")
        budget_keys.add(key)
        thresholds = budget.get("alertThresholds") or []
        if any(not 1 <= threshold <= 100 for threshold in thresholds):
            raise ValueError("Budget alert thresholds must be between 1 and 100.")
    recurring_category_types = {
        "expense": "expense",
        "emi": "expense",
        "income": "income",
        "investment": "investment",
    }
    for item in state["recurring"]:
        account = account_by_id.get(item.get("accountId"))
        if not account:
            raise ValueError("Recurring item references an account that does not exist.")
        category = category_by_id.get(item.get("categoryId"))
        if not category or category["type"] != recurring_category_types[item["type"]]:
            raise ValueError("Recurring item category is missing or has the wrong type.")
    for loan in state["emis"]:
        linked_account = loan.get("accountId")
        if linked_account and linked_account not in account_by_id:
            raise ValueError("Loan references an account that does not exist.")
    for holding in state["investments"]:
        linked_account = holding.get("accountId")
        if linked_account and linked_account not in account_by_id:
            raise ValueError("Investment references an account that does not exist.")
        transfer_id = holding.get("transferId")
        if transfer_id:
            transfer = transaction_by_id.get(transfer_id)
            if not transfer or transfer["type"] != "transfer":
                raise ValueError("Investment transfer link is invalid.")


def write_records(profile, name, records):
    normalized = {
        item: normalize_records(item, read_records(profile, item))
        for item in SCHEMAS
    }
    normalized[name] = normalize_records(name, records)
    write_snapshot(profile, normalized)


def encode_parquet_table(name, records):
    normalized = normalize_records(name, records)
    table = pa.Table.from_pylist(normalized, schema=SCHEMAS[name])
    buffer = io.BytesIO()
    pq.write_table(table, buffer, compression="zstd")
    return buffer.getvalue()


def decode_import_files(files, profile):
    state = {
        name: normalize_records(name, read_records(profile, name))
        for name in SCHEMAS
    }
    imported = {}
    expanded_files = []
    for filename, contents in files:
        basename = Path(filename).name
        if basename.lower().endswith(".zip"):
            try:
                with zipfile.ZipFile(io.BytesIO(contents)) as archive:
                    entries = [item for item in archive.infolist() if not item.is_dir()]
                    total_size = sum(item.file_size for item in entries)
                    if total_size > 100 * 1024 * 1024:
                        raise OverflowError("Ledger ZIP import is limited to 100 MB uncompressed.")
                    for item in entries:
                        if Path(item.filename).name != item.filename:
                            raise ValueError("Ledger ZIP files cannot contain folders.")
                        if item.flag_bits & 0x1:
                            raise ValueError("Password-protected ZIP files are not supported.")
                        expanded_files.append((item.filename, archive.read(item)))
            except (zipfile.BadZipFile, RuntimeError) as exc:
                raise ValueError("{} is not a readable Ledger ZIP file.".format(basename)) from exc
        else:
            expanded_files.append((filename, contents))
    for filename, contents in expanded_files:
        basename = Path(filename).name
        name = basename[:-8] if basename.lower().endswith(".parquet") else ""
        if name not in SCHEMAS:
            raise ValueError("Import accepts Ledger Parquet table files or a Ledger export ZIP.")
        if name in imported:
            raise ValueError("Only one file per Parquet table may be imported.")
        try:
            table = pq.read_table(pa.BufferReader(contents))
            records = table.to_pylist()
        except Exception as exc:
            raise ValueError("{} is not a readable Parquet file.".format(basename)) from exc
        for row in records:
            for key, value in list(row.items()):
                if isinstance(value, date):
                    row[key] = value.isoformat()
        imported[name] = normalize_records(name, records)
    if not imported:
        raise ValueError("Choose at least one .parquet file or Ledger export ZIP.")
    state.update(imported)
    validate_state_integrity(state)
    return state, {name: len(rows) for name, rows in imported.items()}


def apply_import_files(profile, files):
    """Validate, back up, and atomically apply imported tables."""
    with DATA_LOCK:
        state, counts = decode_import_files(files, profile)
        backup_pre_import_snapshot(profile)
        write_snapshot(profile, state)
    return counts




def create_profile(payload):
    full_name = " ".join(str(payload.get("fullName", "")).split())
    username = str(payload.get("username", "")).strip()
    username_key = username.lower()
    if not full_name or len(full_name) > 80:
        raise ValueError("Enter a full name (up to 80 characters).")
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_-]{1,19}", username):
        raise ValueError("Username must be 2–20 characters: letters, numbers, _ or -.")
    profiles = read_profiles()
    if any(profile["usernameKey"] == username_key for profile in profiles):
        raise FileExistsError("That username is already in use.")
    password = str(payload.get("password", ""))
    if password and len(password) < 8:
        raise ValueError("Optional password must be at least 8 characters.")
    if len(password) > 256:
        raise ValueError("Password must be 256 characters or fewer.")

    first_profile = len(profiles) == 0
    data_key()
    profile = {
        "id": str(uuid.uuid4()),
        "fullName": full_name,
        "username": username,
        "usernameKey": username_key,
        "createdAt": date.today().isoformat(),
        "passwordHash": password_hash(password) if password else "",
    }
    user_dir = safe_profile_dir(profile)

    # Preserve data from the previous single-profile layout on first profile creation.
    legacy_tables = {}
    if first_profile:
        for name in SCHEMAS:
            old_path = DATA_DIR / (name + ".parquet")
            if old_path.exists():
                records = read_parquet(old_path).to_pylist()
                for row in records:
                    for key, value in list(row.items()):
                        if isinstance(value, date):
                            row[key] = value.isoformat()
                legacy_tables[name] = normalize_records(name, records)
        if legacy_tables:
            complete_state = {name: legacy_tables.get(name, []) for name in SCHEMAS}
            write_snapshot(profile, complete_state)

    profiles.append(profile)
    write_profiles(profiles)
    if password:
        ensure_key_wrapper(profile, password)
    # Keep the legacy files in place for recoverability, but encrypt their contents too.
    for name in legacy_tables:
        old_path = DATA_DIR / (name + ".parquet")
        atomic_write(old_path, pa.Table.from_pylist(
            legacy_tables[name], schema=SCHEMAS[name]
        ), name)
    return profile, first_profile












def set_profile_password(profile, current_password, new_password):
    current_password = str(current_password or "")
    new_password = str(new_password or "")
    if new_password and len(new_password) < 8:
        raise ValueError("Optional password must be at least 8 characters.")
    if len(new_password) > 256:
        raise ValueError("Password must be 256 characters or fewer.")
    profiles = read_profiles()
    for item in profiles:
        if item["id"] != profile["id"]:
            continue
        existing = item.get("passwordHash") or ""
        if existing and not password_matches(current_password, existing):
            raise PermissionError("Current password is incorrect.")
        item["passwordHash"] = password_hash(new_password) if new_password else ""
        write_profiles(profiles)
        if new_password:
            ensure_key_wrapper(item, new_password)
        else:
            remove_key_wrapper(item)
        return item
    raise ValueError("Profile not found.")


def suggest_receipt_category(profile, merchant, description):
    """Return the first matching eligible category; regex rules are skipped."""
    merchant = str(merchant or "")
    description = str(description or "")
    if len(merchant) + len(description) > 4000:
        raise ValueError("Category suggestion text is too long.")
    text = (merchant + "\n" + description).casefold()
    categories = {
        item["id"]: item
        for item in read_records(profile, "categories")
        if item.get("type") == "expense" and not item.get("archived", False)
    }
    rules = [
        rule for rule in read_records(profile, "categoryRules")
        if rule.get("enabled") is True
        and rule.get("categoryId") in categories
        and rule.get("matchType") in {"contains", "startsWith"}
    ]
    rules.sort(key=lambda rule: (-int(rule.get("priority") or 0), str(rule["id"])))
    for rule in rules:
        pattern = str(rule.get("pattern") or "").casefold()
        if not pattern:
            continue
        matched = (
            pattern in text if rule["matchType"] == "contains"
            else text.startswith(pattern)
        )
        if matched:
            category = categories[rule["categoryId"]]
            return {
                "categoryID": category["id"],
                "categoryName": category["name"],
                "ruleID": rule["id"],
            }
    return {}


def extract_receipt_fields(text):
    """Extract conservative editable suggestions from in-memory OCR text."""
    lines = [line.strip() for line in str(text or "").splitlines() if line.strip()]
    if len(str(text or "")) > 100_000:
        raise ValueError("Receipt OCR text is too long to analyze.")

    merchant = next(
        (
            line for line in lines[:8]
            if line.casefold() not in {"amazon.in"}
            and not re.search(r"tax invoice|bill of supply|cash memo|original for recipient", line, re.I)
            and not re.search(r"^(sold by|billing address|shipping address|order number|invoice number)\b", line, re.I)
        ),
        "",
    )
    if lines and lines[0].casefold() == "amazon.in":
        merchant = "Amazon.in"

    date_text = ""
    for label in ("invoice\\s*date", "order\\s*date"):
        match = re.search(
            rf"\b{label}\b\s*[:#-]?\s*(\d{{1,4}}[./-]\d{{1,2}}[./-]\d{{2,4}})",
            str(text or ""),
            re.I,
        )
        if match:
            raw_date = match.group(1)
            for date_format in (
                "%d.%m.%Y", "%d/%m/%Y", "%d-%m-%Y",
                "%Y-%m-%d", "%Y/%m/%d",
                "%d.%m.%y", "%d/%m/%y", "%d-%m-%y",
            ):
                try:
                    date_text = datetime.strptime(raw_date, date_format).date().isoformat()
                    break
                except ValueError:
                    continue
            if date_text:
                break

    def amounts(line):
        found = re.findall(
            r"(?<!\d)(?:₹\s*)?(\d{1,3}(?:,\d{3})+|\d+)\.(\d{2})(?!\d)",
            line,
        )
        return [float(whole.replace(",", "") + "." + fraction) for whole, fraction in found]

    labeled_candidates = []
    for index, line in enumerate(lines):
        lower = line.casefold()
        if re.search(r"\binvoice\s*value\b", lower):
            priority = 4
        elif re.search(r"\b(grand\s+total|amount\s+payable|net\s+payable)\b", lower):
            priority = 3
        elif re.search(r"\btotal\b", lower) and not re.search(r"\b(subtotal|tax\s+total)\b", lower):
            priority = 2
        else:
            continue
        candidates = amounts(line)
        if not candidates and index + 1 < len(lines):
            candidates = amounts(lines[index + 1])
        if candidates:
            labeled_candidates.append((priority, index, candidates[-1]))

    if labeled_candidates:
        total = max(labeled_candidates, key=lambda item: (item[0], item[1]))[2]
    else:
        all_candidates = [amount for line in lines for amount in amounts(line)]
        total = all_candidates[-1] if all_candidates else None

    description = ""
    header_index = next(
        (
            index for index, line in enumerate(lines)
            if re.search(r"\bdescription\b", line, re.I)
            and not re.search(r"tax invoice|bill of supply", line, re.I)
        ),
        None,
    )
    if header_index is not None:
        item_lines = []
        for line in lines[header_index + 1:]:
            if re.search(r"\b(total|amount in words|invoice value)\b", line, re.I):
                break
            if re.search(r"\b(hsn|gst registration|payment transaction|authorized signatory)\b", line, re.I):
                continue
            line = re.split(r"₹|\bINR\b", line, maxsplit=1, flags=re.I)[0]
            line = re.sub(r"^\s*\d+\s+", "", line)
            if line and not re.fullmatch(r"[\d\s.,%|/-]+", line):
                item_lines.append(line)
        description = " ".join(item_lines).strip()

    return {
        "merchant": merchant,
        "description": description,
        "amount": f"{total:.2f}" if total is not None else "",
        "date": date_text,
    }



