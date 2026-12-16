"""Makes the NOCTIS update signing key. Run ONCE, on a trusted PC.

  python tools/ota/make_keys.py

- The private key goes to ~/.noctis-ota/signing-key.pem (outside the repo). Whoever holds it can put software on every
  NOCTIS. Back it up (password manager and a USB stick). If it is lost, boards already sold can only be updated again
  with a cable.
- The public key goes into ai/noctis-overlay/board/noctis_ota_key.h. Commit that file, then build and flash a new
  firmware once by cable: from then on that firmware only accepts updates signed with this key.
"""
import os
import sys

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ec

import noctis_ota as o


def main() -> int:
    if o.PRIVATE_KEY.exists():
        print(f"There is already a key at {o.PRIVATE_KEY}. Not touching it.\n"
              "Making a second key would lock every NOCTIS that already has the first one out of updates.")
        return 1
    o.KEY_DIR.mkdir(parents=True, exist_ok=True)
    key = ec.generate_private_key(ec.SECP256R1())
    o.PRIVATE_KEY.write_bytes(key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                                serialization.NoEncryption()))
    try:
        os.chmod(o.PRIVATE_KEY, 0o600)
    except OSError:
        pass
    o.KEY_HEADER.write_text(o.key_header_text(o.public_bytes(key)))
    print(f"Private key: {o.PRIVATE_KEY}   <- back this up, never commit it, never send it in chat")
    print(f"Public key written to {o.KEY_HEADER}   <- commit this one")
    return 0


if __name__ == "__main__":
    sys.exit(main())
