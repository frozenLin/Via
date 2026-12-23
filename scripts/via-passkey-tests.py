"""ViaTest only. WebAuthn on localhost, with a disposable Chromium virtual authenticator.

Run with python3 -IB in a test environment containing webauthn (see docs/Via/PASSKEYS.md).
The page posts public responses directly to the local verifier. The command log gets status only.
"""
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from queue import Queue
import secrets
import sys
from threading import Thread

import webauthn as wa
from webauthn.helpers.structs import (
    AuthenticatorAttachment, AuthenticatorSelectionCriteria, ResidentKeyRequirement,
    UserVerificationRequirement,
)

sys.path.insert(0, str(Path(__file__).resolve().parent))
from via_login_probe import Browser, workspace


class Site(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def allowed(self):
        return self.path == self.server.path and self.headers.get("Host") == self.server.host

    def do_GET(self):
        if not self.allowed():
            return self.send_error(404)
        self.send_response(200)
        self.send_header("Content-Type", "text/html")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Security-Policy", "default-src 'none'; connect-src 'self'; frame-ancestors 'none'")
        self.end_headers()
        self.wfile.write(b"<!doctype html><title>WebAuthn QA</title>")

    def do_POST(self):
        length = self.headers.get("Content-Length", "")
        if (not self.allowed() or self.headers.get("Origin") != self.server.origin or
                not length.isdecimal() or not 0 < int(length) <= 65536):
            return self.send_error(403)
        self.server.responses.put(self.rfile.read(int(length)).decode("ascii"))
        self.send_response(204)
        self.end_headers()


def protocol(app, method, **params):
    raw = app.cdp(method, **params).partition("→")[2].strip()
    if not raw.startswith("{"):
        raise RuntimeError(method + " unavailable")
    return json.loads(raw)


def evaluate(app, expression):
    reply = protocol(app, "Runtime.evaluate", expression=expression,
                     userGesture=True, returnByValue=True, awaitPromise=True)
    return reply["result"].get("value")


def ceremony(app, options, *, register=False, cancel=False):
    method, kind = ("create", "Creation") if register else ("get", "Request")
    expression = """
    (async () => {
        const publicKey = PublicKeyCredential.parse%sOptionsFromJSON(%s);
        const controller = new AbortController();
        try {
            const pending = navigator.credentials.%s({publicKey, signal: controller.signal});
            if (%s) controller.abort();
            const credential = await pending;
            const reply = await fetch(location.pathname, {method:'POST', body:JSON.stringify(credential)});
            return reply.ok ? 'sent' : 'failed';
        } catch (error) { return error.name; }
    })()
    """ % (kind, wa.options_to_json(options), method, json.dumps(cancel))
    result = evaluate(app, expression)
    assert result == ("AbortError" if cancel else "sent"), (method, result)


def run():
    with workspace() as root, Browser(root) as app, ThreadingHTTPServer(("127.0.0.1", 0), Site) as site:
        site.host = f"localhost:{site.server_port}"
        site.origin = "http://" + site.host
        site.path = "/" + secrets.token_hex(16)
        site.responses = Queue()
        Thread(target=site.serve_forever, daemon=True).start()
        try:
            app.page(site.origin + site.path)
            assert evaluate(app, "isSecureContext && location.href === " + json.dumps(site.origin + site.path))
            protocol(app, "WebAuthn.enable", enableUI=False)
            virtual = protocol(app, "WebAuthn.addVirtualAuthenticator", options=dict(
                protocol="ctap2", transport="internal", hasResidentKey=True, hasUserVerification=True,
                automaticPresenceSimulation=True, isUserVerified=True))
            authenticator = virtual["authenticatorId"]
            assert authenticator

            user = secrets.token_bytes(32)
            required = UserVerificationRequirement.REQUIRED
            selection = AuthenticatorSelectionCriteria(authenticator_attachment=AuthenticatorAttachment.PLATFORM,
                                                       resident_key=ResidentKeyRequirement.REQUIRED,
                                                       user_verification=required)
            creation = wa.generate_registration_options(rp_id="localhost", rp_name="ViaTest", user_id=user,
                                                        user_name="sample", authenticator_selection=selection)
            ceremony(app, creation, register=True)
            checks = dict(expected_rp_id="localhost", expected_origin=site.origin, require_user_verification=True)
            key = wa.verify_registration_response(credential=site.responses.get(timeout=2),
                                                  expected_challenge=creation.challenge, **checks)
            print("PASS virtual passkey registration and user verification")

            protocol(app, "WebAuthn.setAutomaticPresenceSimulation", authenticatorId=authenticator, enabled=False)
            request = wa.generate_authentication_options(rp_id="localhost", user_verification=required)
            ceremony(app, request, cancel=True)
            assert site.responses.empty()
            print("PASS cancelled request produced no credential")

            protocol(app, "WebAuthn.setAutomaticPresenceSimulation", authenticatorId=authenticator, enabled=True)
            request = wa.generate_authentication_options(rp_id="localhost", user_verification=required)
            ceremony(app, request)
            answer = json.loads(site.responses.get(timeout=2))
            result = wa.verify_authentication_response(credential=answer, expected_challenge=request.challenge,
                                                       credential_public_key=key.credential_public_key,
                                                       credential_current_sign_count=key.sign_count, **checks)
            assert result.credential_id == key.credential_id and result.user_verified
            assert wa.base64url_to_bytes(answer["response"]["userHandle"]) == user
            print("PASS discoverable sign-in, origin, challenge, signature and account binding")
            protocol(app, "WebAuthn.removeVirtualAuthenticator", authenticatorId=authenticator)
            protocol(app, "WebAuthn.disable")
        finally:
            site.shutdown()


if __name__ == "__main__":
    run()
