#!/usr/bin/env python3
"""Private stdin/stdout bridge to Ledger's encrypted Parquet engine."""
import base64
import json
import os
import sys
from pathlib import Path

runtime = Path(os.environ["LEDGER_RUNTIME"])
sys.path.insert(0, str(runtime))
import server  # noqa: E402


def profile_for(payload):
    profile_id = payload.get("profileID")
    profile = next((item for item in server.read_profiles() if item["id"] == profile_id), None)
    if not profile:
        raise PermissionError("Sign in to Ledger again.")
    return profile


def public_profile(profile):
    return {
        "id": profile["id"],
        "fullName": profile["fullName"],
        "username": profile["username"],
        "hasPassword": bool(profile.get("passwordHash")),
    }


def state(profile):
    return {name: server.read_records(profile, name) for name in server.SCHEMAS}


def dispatch(payload):
    action = payload.get("action")
    if action == "profiles":
        return {"count": len(server.read_profiles())}
    if action == "maintenance":
        return {"backupsCreated": server.backup_due_profiles()}
    if action == "signin":
        username = str(payload.get("username", "")).strip()
        password = str(payload.get("password", ""))
        profile = server.find_profile(username)
        if not profile:
            raise PermissionError("Username or password is incorrect.")
        stored_hash = profile.get("passwordHash") or ""
        if stored_hash and not server.password_matches(password, stored_hash):
            raise PermissionError("Password is incorrect.")
        if not stored_hash and password:
            raise PermissionError("This profile has no password. Leave it blank.")
        return {"profile": public_profile(profile), "profileID": profile["id"]}
    if action == "create":
        profile, first_profile = server.create_profile(payload)
        return {"profile": public_profile(profile), "profileID": profile["id"], "firstProfile": first_profile}
    if action == "state":
        profile = profile_for(payload)
        return {
            "profile": public_profile(profile),
            "data": state(profile),
            "revision": server.snapshot_generation(profile),
        }
    if action == "categorize":
        profile = profile_for(payload)
        return server.suggest_receipt_category(
            profile,
            payload.get("merchant", ""),
            payload.get("description", ""),
        )
    if action == "receiptFields":
        return server.extract_receipt_fields(payload.get("text", ""))
    if action == "save":
        profile = profile_for(payload)
        records = payload.get("data")
        if not isinstance(records, dict) or set(records) != set(server.SCHEMAS):
            raise ValueError("A complete state snapshot is required.")
        normalized = {name: server.normalize_records(name, records[name]) for name in server.SCHEMAS}
        server.validate_state_integrity(normalized)
        with server.DATA_LOCK:
            current = server.snapshot_generation(profile)
            expected = str(payload.get("revision", ""))
            if expected and expected != current:
                raise RuntimeError("This profile changed elsewhere. Reload before saving.")
            server.write_snapshot(profile, normalized)
            return {"revision": server.snapshot_generation(profile)}
    if action == "password":
        profile = profile_for(payload)
        updated = server.set_profile_password(
            profile,
            str(payload.get("currentPassword", "")),
            str(payload.get("newPassword", "")),
        )
        return {"hasPassword": bool(updated.get("passwordHash"))}
    if action == "export":
        profile = profile_for(payload)
        table = str(payload.get("table") or "")
        if table:
            if table not in server.SCHEMAS:
                raise ValueError("Unknown table.")
            data = server.encode_parquet_table(table, server.read_records(profile, table))
            filename = table + ".parquet"
        else:
            import io
            import zipfile
            buffer = io.BytesIO()
            with zipfile.ZipFile(buffer, "w", zipfile.ZIP_DEFLATED) as archive:
                for name in server.SCHEMAS:
                    contents = server.encode_parquet_table(name, server.read_records(profile, name))
                    archive.writestr(name + ".parquet", contents)
            data, filename = buffer.getvalue(), "ledger-export.zip"
        return {"filename": filename, "data": base64.b64encode(data).decode("ascii")}
    if action == "import":
        profile = profile_for(payload)
        files = [(item["name"], base64.b64decode(item["data"])) for item in payload.get("files", [])]
        return {"imported": server.apply_import_files(profile, files)}
    if action == "logout":
        return {"signedOut": True}
    raise ValueError("Unknown native Ledger operation.")


try:
    request = json.loads(sys.stdin.readline())
    result = dispatch(request)
    print(json.dumps({"ok": True, "result": result}, separators=(",", ":")))
except Exception as exc:
    print(json.dumps({"ok": False, "error": str(exc)}, separators=(",", ":")))
sys.stdout.flush()
os._exit(0)
