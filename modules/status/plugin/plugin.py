"""CryptPad plugin for the status-page core.

CryptPad has no API that tells whether a token is a live session, so every
gated route answers 401 and the page serves only the public reliability view.
"""


def authenticate(headers):
    return None


def sections():
    return {}
