#!/usr/bin/env python3
"""Prepare manual distribution signing assets via the App Store Connect API.

Cloud signing (automatic signing at export time) requires an Admin API key /
cloud-managed distribution certificate access, which the existing key does
not have ("Cloud signing permission error"). Instead, create (or reuse) an
Apple Distribution certificate bound to a private key we control, plus an
IOS_APP_STORE provisioning profile, and export with manual signing.

Env: APPLE_API_KEY, APPLE_API_ISSUER, ASC_KEY_PATH (.p8), DIST_KEY_PATH
(RSA private key PEM), BUNDLE_ID. Argv[1]: output directory.
Writes cert.pem and profile.mobileprovision there; appends
DIST_PROFILE_NAME to $GITHUB_ENV when present.
"""
import base64
import json
import os
import sys
import time
import urllib.error
import urllib.parse
import urllib.request

import jwt
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.x509.oid import NameOID

API = "https://api.appstoreconnect.apple.com"


def make_token():
    with open(os.environ["ASC_KEY_PATH"]) as f:
        key = f.read()
    now = int(time.time())
    return jwt.encode(
        {"iss": os.environ["APPLE_API_ISSUER"], "iat": now, "exp": now + 1200,
         "aud": "appstoreconnect-v1"},
        key, algorithm="ES256",
        headers={"kid": os.environ["APPLE_API_KEY"], "typ": "JWT"})


TOKEN = make_token()


def api(method, path, payload=None, fatal=True):
    url = path if path.startswith("http") else API + path
    data = json.dumps(payload).encode() if payload is not None else None
    req = urllib.request.Request(url, data=data, method=method, headers={
        "Authorization": f"Bearer {TOKEN}",
        "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req) as resp:
            return json.loads(resp.read().decode())
    except urllib.error.HTTPError as e:
        body = e.read().decode(errors="replace")
        print(f"ASC API {method} {path} -> HTTP {e.code}: {body}")
        if fatal:
            raise SystemExit(1)
        return None


def list_all(path):
    items, included = [], []
    while path:
        page = api("GET", path)
        items += page.get("data", [])
        included += page.get("included", [])
        path = page.get("links", {}).get("next")
    return items, included


def main():
    out_dir = sys.argv[1]
    bundle_id = os.environ["BUNDLE_ID"]
    os.makedirs(out_dir, exist_ok=True)

    with open(os.environ["DIST_KEY_PATH"], "rb") as f:
        dist_key = serialization.load_pem_private_key(f.read(), password=None)
    our_numbers = dist_key.public_key().public_numbers()

    # Inventory first (diagnoses role/limit problems from the run log).
    all_certs, _ = list_all("/v1/certificates?limit=200")
    for c in all_certs:
        a = c["attributes"]
        print(f"existing certificate: type={a.get('certificateType')} "
              f"name={a.get('name')} expires={a.get('expirationDate')} "
              f"id={c['id']}")
    if not all_certs:
        print("existing certificates: none")

    # Reuse a distribution certificate matching our private key, else create.
    cert = None
    certs = [c for c in all_certs if c["attributes"].get("certificateType")
             in ("DISTRIBUTION", "IOS_DISTRIBUTION")]
    for c in certs:
        der = base64.b64decode(c["attributes"]["certificateContent"])
        pub = x509.load_der_x509_certificate(der).public_key().public_numbers()
        if (pub.n, pub.e) == (our_numbers.n, our_numbers.e):
            cert = c
            print(f"Reusing distribution certificate {c['id']}")
            break
    if cert is None:
        csr = (x509.CertificateSigningRequestBuilder()
               .subject_name(x509.Name([
                   x509.NameAttribute(NameOID.COMMON_NAME,
                                      "PriceTagA Distribution")]))
               .sign(dist_key, hashes.SHA256()))
        csr_pem = csr.public_bytes(serialization.Encoding.PEM).decode()
        for cert_type in ("DISTRIBUTION", "IOS_DISTRIBUTION"):
            resp = api("POST", "/v1/certificates", {"data": {
                "type": "certificates",
                "attributes": {"csrContent": csr_pem,
                               "certificateType": cert_type}}}, fatal=False)
            if resp is not None:
                cert = resp["data"]
                print(f"Created {cert_type} certificate {cert['id']}")
                break
        if cert is None:
            print("::error::Could not create a distribution certificate "
                  "with this API key (see HTTP errors above). The key "
                  "likely lacks the Admin role / Certificates access.")
            raise SystemExit(1)

    der = base64.b64decode(cert["attributes"]["certificateContent"])
    cert_pem = x509.load_der_x509_certificate(der).public_bytes(
        serialization.Encoding.PEM)
    with open(os.path.join(out_dir, "cert.pem"), "wb") as f:
        f.write(cert_pem)

    # Resolve the bundle id resource.
    q = urllib.parse.urlencode({"filter[identifier]": bundle_id})
    bundles, _ = list_all(f"/v1/bundleIds?{q}")
    if not bundles:
        print(f"::error::Bundle id {bundle_id} not registered")
        raise SystemExit(1)
    bundle_res_id = bundles[0]["id"]

    # Reuse an active App Store profile for this bundle + certificate.
    profile = None
    profiles, _ = list_all(
        "/v1/profiles?filter[profileType]=IOS_APP_STORE"
        "&include=bundleId,certificates&limit=200")
    for p in profiles:
        if p["attributes"].get("profileState") != "ACTIVE":
            continue
        rel = p.get("relationships", {})
        if rel.get("bundleId", {}).get("data", {}).get("id") != bundle_res_id:
            continue
        cert_ids = [d["id"] for d in
                    rel.get("certificates", {}).get("data", [])]
        if cert["id"] in cert_ids:
            profile = p
            print(f"Reusing provisioning profile {p['attributes']['name']}")
            break
    if profile is None:
        name = f"PriceTagA App Store {int(time.time())}"
        profile = api("POST", "/v1/profiles", {"data": {
            "type": "profiles",
            "attributes": {"name": name, "profileType": "IOS_APP_STORE"},
            "relationships": {
                "bundleId": {"data": {"type": "bundleIds",
                                      "id": bundle_res_id}},
                "certificates": {"data": [{"type": "certificates",
                                           "id": cert["id"]}]}}}})["data"]
        print(f"Created provisioning profile {name}")

    with open(os.path.join(out_dir, "profile.mobileprovision"), "wb") as f:
        f.write(base64.b64decode(profile["attributes"]["profileContent"]))

    env_file = os.environ.get("GITHUB_ENV")
    if env_file:
        with open(env_file, "a") as f:
            f.write(f"DIST_PROFILE_NAME={profile['attributes']['name']}\n")


if __name__ == "__main__":
    main()
