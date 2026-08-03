import os

from flask import Flask, render_template_string

app = Flask(__name__)
FLAG = os.environ.get("FLAG", "flag{missing_flag_env}").encode()
KEY = os.environ.get("XOR_KEY", "ctf!").encode()


def xor_repeat(data: bytes, key: bytes) -> bytes:
    return bytes(b ^ key[i % len(key)] for i, b in enumerate(data))


CIPHERTEXT_HEX = xor_repeat(FLAG, KEY).hex()

PAGE = """
<!doctype html>
<title>Intercepted Transmission</title>
<h1>Intercepted Transmission</h1>
<p>Our team intercepted this encrypted message. Field intel says it was
encrypted with a short repeating XOR key, and that these messages always
start with a predictable header. Recover the plaintext.</p>
<pre>{{ ciphertext }}</pre>
<p><small>Hint: flags in this CTF look like <code>flag{...}</code>.</small></p>
"""


@app.route("/")
def index():
    return render_template_string(PAGE, ciphertext=CIPHERTEXT_HEX)


@app.route("/healthz")
def healthz():
    # trigger CI image build
    return "ok"


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=5000)
