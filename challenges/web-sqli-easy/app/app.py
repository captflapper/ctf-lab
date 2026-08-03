import os
import sqlite3

from flask import Flask, render_template_string, request

app = Flask(__name__)
FLAG = os.environ.get("FLAG", "flag{missing_flag_env}")
DB_PATH = "/tmp/users.db"

PAGE = """
<!doctype html>
<title>Widget Co. Admin Login</title>
<h1>Widget Co. Internal Admin Login</h1>
<form method="post">
  <input name="username" placeholder="username"><br><br>
  <input name="password" placeholder="password" type="password"><br><br>
  <button type="submit">Login</button>
</form>
{% if message %}<p>{{ message }}</p>{% endif %}
"""


def init_db():
    conn = sqlite3.connect(DB_PATH)
    conn.execute("CREATE TABLE IF NOT EXISTS users (username TEXT, password TEXT)")
    conn.execute("DELETE FROM users")
    conn.execute(
        "INSERT INTO users (username, password) VALUES (?, ?)",
        ("admin", os.urandom(16).hex()),
    )
    conn.commit()
    conn.close()


@app.route("/", methods=["GET", "POST"])
def login():
    message = None
    if request.method == "POST":
        username = request.form.get("username", "")
        password = request.form.get("password", "")
        conn = sqlite3.connect(DB_PATH)
        cur = conn.cursor()
        # Intentionally vulnerable: string-formatted query, the classic
        # ' OR '1'='1 SQLi bypass target for this challenge.
        query = "SELECT * FROM users WHERE username = '%s' AND password = '%s'" % (
            username,
            password,
        )
        try:
            cur.execute(query)
            row = cur.fetchone()
        except sqlite3.Error as exc:
            row = None
            message = f"DB error: {exc}"
        conn.close()
        if row:
            message = f"Welcome, admin! Flag: {FLAG}"
        elif message is None:
            message = "Login failed."
    return render_template_string(PAGE, message=message)


@app.route("/healthz")
def healthz():
    # trigger CI image build
    return "ok"


init_db()

if __name__ == "__main__":
    app.run(host="0.0.0.0", port=5000)
