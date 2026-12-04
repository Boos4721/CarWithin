#!/usr/bin/env python3
"""Upload the local MFi identity as encrypted Codemagic app variables."""

import argparse
import base64
import getpass
import json
import os
from pathlib import Path
import sys
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen


API = "https://codemagic.io/api/v3"
DEFAULT_APP_ID = "6b12e8e80ff53923443be0e2"
DEFAULT_GROUP = "carwithin-mfi-identity"
VARIABLES = {
    "MFI_CERTIFICATE_P7B_BASE64": "certificate.p7b",
    "MFI_LEAF_CER_BASE64": "leaf.cer",
    "MFI_PRIVATE_X963_BASE64": "private.x963",
}


class CodemagicError(Exception):
    pass


class Client:
    def __init__(self, token):
        self.token = token

    def request(self, method, path, body=None):
        data = None if body is None else json.dumps(body).encode()
        request = Request(
            API + path,
            data=data,
            method=method,
            headers={
                "Accept": "application/json",
                "Content-Type": "application/json",
                "x-auth-token": self.token,
            },
        )
        try:
            with urlopen(request, timeout=30) as response:
                raw = response.read()
        except HTTPError as error:
            # API validation details can echo submitted fields; never print them.
            error.close()
            raise CodemagicError(f"Codemagic API returned HTTP {error.code}") from None
        except URLError as error:
            raise CodemagicError(f"Codemagic API connection failed: {error.reason}") from None
        if not raw:
            return {}
        try:
            return json.loads(raw)
        except json.JSONDecodeError:
            raise CodemagicError("Codemagic API returned invalid JSON") from None


def paged_data(client, path):
    result = []
    page = 1
    while True:
        response = client.request("GET", f"{path}?page={page}&page_size=100")
        batch = response.get("data", [])
        if not isinstance(batch, list):
            raise CodemagicError("Unexpected list response from Codemagic API")
        result.extend(batch)
        total_pages = response.get("total_pages", page)
        if page >= total_pages:
            return result
        page += 1


def ensure_group(client, app_id, group_name):
    path = f"/apps/{app_id}/variable-groups"
    for group in paged_data(client, path):
        if group.get("name") == group_name:
            return group["id"]
    response = client.request("POST", path, {"name": group_name})
    group = response.get("data", response)
    if not group.get("id"):
        raise CodemagicError("Created variable group response had no id")
    return group["id"]


def identity_values(directory):
    directory = Path(directory)
    try:
        from package_identity import validate_identity
    except ImportError:
        raise CodemagicError("Install the cryptography package to validate MFi files") from None
    try:
        validate_identity(directory)
    except Exception as error:
        raise CodemagicError(f"MFi identity validation failed ({type(error).__name__})") from None
    values = {}
    for name, filename in VARIABLES.items():
        path = directory / filename
        if path.is_symlink() or not path.is_file():
            raise CodemagicError(f"Missing identity file: {path}")
        data = path.read_bytes()
        if not data or len(data) > 65_536:
            raise CodemagicError(f"Invalid identity file size: {path}")
        values[name] = base64.b64encode(data).decode("ascii")
    return values


def upload(client, group_id, values):
    path = f"/variable-groups/{group_id}/variables"
    current = paged_data(client, path)
    by_name = {item.get("name"): item for item in current}
    new_variables = []
    updated = []
    for name, value in values.items():
        existing = by_name.get(name)
        if existing:
            client.request(
                "PATCH",
                f"{path}/{existing['id']}",
                {"value": value, "secure": True},
            )
            updated.append(name)
        else:
            new_variables.append({"name": name, "value": value})
    if new_variables:
        client.request("POST", path, {"secure": True, "variables": new_variables})
    return updated, [item["name"] for item in new_variables]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app-id", default=DEFAULT_APP_ID, help="Codemagic app id")
    parser.add_argument("--group", default=DEFAULT_GROUP, help="Codemagic variable group")
    parser.add_argument(
        "--identity-directory",
        type=Path,
        default=Path("App/BundledIdentity"),
        help="Directory containing certificate.p7b, leaf.cer and private.x963",
    )
    args = parser.parse_args()

    token = os.environ.get("CM_API_TOKEN")
    if not token and sys.stdin.isatty():
        token = getpass.getpass("Codemagic API token: ")
    if not token:
        parser.error("Set CM_API_TOKEN or run interactively to enter your Codemagic API token")

    try:
        values = identity_values(args.identity_directory)
        client = Client(token)
        group_id = ensure_group(client, args.app_id, args.group)
        updated, created = upload(client, group_id, values)
    except CodemagicError as error:
        print(f"Codemagic MFi setup failed: {error}", file=sys.stderr)
        return 1

    print(f"Configured encrypted variables in group '{args.group}'.")
    if created:
        print("Created: " + ", ".join(created))
    if updated:
        print("Updated: " + ", ".join(updated))
    print("Variable values are not displayed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
