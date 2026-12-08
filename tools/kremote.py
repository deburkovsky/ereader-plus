#!/usr/bin/env python3
"""Управление Kindle через приватный GitHub-репозиторий (работает в любой сети).

    python3 tools/kremote.py run 'tail /var/local/kindleplus/kindleplus.log'
    python3 tools/kremote.py push            # залить KindlePlus и переустановить
    python3 tools/kremote.py screen          # нарисовать экран сна и забрать снимок -> output/kindle-screen.png
    python3 tools/kremote.py snap            # снимок того, что сейчас на экране -> output/kindle-now.png
    python3 tools/kremote.py awake on|off    # не давать Kindle уснуть, пока работаем
    python3 tools/kremote.py queue '<cmd>'   # в очередь, без ожидания (выполнится при пробуждении)

Kindle выполняет команды, пока не спит и подключён к Wi-Fi (опрос раз в ~20 с).
"""
from __future__ import annotations

import base64
import gzip
import io
import json
import subprocess
import sys
import tarfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT / "host"))
import kpconfig  # noqa: E402
REPO = kpconfig.get("KINDLEPLUS_REPO")     # приватный репозиторий (config.env)
OUT = ROOT / "output"


def api(method: str, path: str, body: dict | None = None, raw: bool = False) -> tuple[int, bytes]:
    cmd = ["gh", "api", "-X", method, f"repos/{REPO}/contents/{path}", "-i"]
    if raw:
        cmd += ["-H", "Accept: application/vnd.github.raw"]
    if body is not None:
        cmd += ["--input", "-"]
    try:
        p = subprocess.run(cmd, input=json.dumps(body).encode() if body is not None else None,
                           capture_output=True, timeout=90)
    except subprocess.TimeoutExpired:
        return 0, b"timeout"
    head, _, data = p.stdout.partition(b"\r\n\r\n")
    status = int(head.split(b" ")[1]) if head.startswith(b"HTTP") else 0
    return status, data


def sha_of(path: str) -> str | None:
    code, data = api("GET", path)
    return json.loads(data).get("sha") if code == 200 else None


def put(path: str, content: bytes, msg: str) -> None:
    for attempt in range(4):            # 409 = файл успели поменять с другой стороны — берём свежий sha и повторяем
        body = {"message": msg, "content": base64.b64encode(content).decode()}
        if sha := sha_of(path):
            body["sha"] = sha
        code, data = api("PUT", path, body)
        if code in (200, 201):
            return
        if code not in (409, 422):
            break
        time.sleep(2 + attempt * 2)
    raise RuntimeError(f"PUT {path}: {code} {data[:200]!r}")


def delete(path: str) -> None:
    if sha := sha_of(path):
        api("DELETE", path, {"message": f"cleanup {path}", "sha": sha})


def get(path: str) -> bytes | None:
    code, data = api("GET", path, raw=True)
    return data if code == 200 else None


def listdir(path: str) -> list[str]:
    """Имена файлов в папке репозитория. Нет папки — []. Любая другая ошибка — исключение
    (иначе сбой GitHub выглядел бы как «очередь пуста» и плодил дубликаты команд)."""
    code, data = api("GET", path)
    if code == 200:
        return [x["name"] for x in json.loads(data)]
    if code == 404:
        return []
    raise RuntimeError(f"GET {path}: {code} {data[:120]!r}")


def cid_age(name: str) -> float:
    """Возраст команды по метке времени в её имени (prefix-YYYYmmdd-HHMMSS[.sh/.out]), сек."""
    import re
    m = re.search(r"(\d{8}-\d{6})", name)
    if not m:
        return 0
    return time.time() - time.mktime(time.strptime(m.group(1), "%Y%m%d-%H%M%S"))


def pending(prefix: str) -> bool:
    """Есть ли невыполненная команда с таким префиксом. Висящая без ответа больше суток — мёртвая: удаляем."""
    done = {n[:-4] for n in listdir("remote/results")}
    alive = False
    for n in listdir("remote/commands"):
        if not n.startswith(prefix) or n[:-3] in done:
            continue
        if cid_age(n) > 86400:
            delete(f"remote/commands/{n}")
        else:
            alive = True
    return alive


def queue(prefix: str, script: str) -> str:
    cid = prefix + time.strftime("%Y%m%d-%H%M%S")
    put(f"remote/commands/{cid}.sh", script.encode(), f"command {cid}")
    return cid


def cleanup() -> None:
    """Убрать выполненные команды и их результаты; зашифрованные ключи — как только их забрали."""
    for name in listdir("remote/results"):
        if cid_age(name) < 600:            # свежие не трогаем: их может ждать `just k` / push
            continue
        cid = name[:-4]
        delete(f"remote/results/{name}")
        delete(f"remote/commands/{cid}.sh")
    if not any(n.startswith("update-") for n in listdir("remote/commands")):
        delete("remote/files/secret.enc")


def run(script: str, timeout: int = 240, quiet: bool = False, prefix: str = "") -> str:
    cid = prefix + time.strftime("%Y%m%d-%H%M%S")
    put(f"remote/commands/{cid}.sh", script.encode(), f"command {cid}")
    if not quiet:
        print(f"→ команда {cid} отправлена, жду Kindle (он должен не спать и быть в Wi-Fi)…", file=sys.stderr)
    deadline = time.time() + timeout
    while time.time() < deadline:
        time.sleep(6)
        out = get(f"remote/results/{cid}.out")
        if out is not None:
            delete(f"remote/commands/{cid}.sh")
            delete(f"remote/results/{cid}.out")
            return out.decode(errors="replace")
    delete(f"remote/commands/{cid}.sh")
    sys.exit(f"Kindle не ответил за {timeout} с: спит, без Wi-Fi или KindlePlus не запущен.")


def secret_blob() -> bytes | None:
    """Секреты (.secrets/kindle.env), зашифрованные токеном GitHub, который уже есть на Kindle."""
    env = ROOT / ".secrets" / "kindle.env"
    if not env.exists():
        return None
    token = next((l.split("=", 1)[1].strip().strip("'\"") for l in env.read_text().splitlines()
                  if l.startswith("KINDLE_GITHUB_TOKEN=")), "")
    p = subprocess.run(["openssl", "enc", "-aes-256-cbc", "-md", "sha256", "-salt", "-a", "-A", "-pass", "env:KP_TOKEN"],
                       input=env.read_bytes(), capture_output=True, env={"KP_TOKEN": token, "PATH": "/usr/bin:/bin:/opt/homebrew/bin"})
    return p.stdout or None


def cmd_push() -> None:
    src = ROOT / "device" / "kindleplus"
    if blob := secret_blob():
        put("remote/files/secret.enc", blob, "secrets (encrypted)")
        print(run(prefix="update-", script='gh_get remote/files/secret.enc /tmp/s.enc && '
                  'openssl enc -d -aes-256-cbc -md sha256 -a -A -pass "pass:$KINDLE_GITHUB_TOKEN" -in /tmp/s.enc '
                  '-out /var/local/kindleplus/secret.env.new 2>/dev/null && grep -q KINDLE_GITHUB_TOKEN /var/local/kindleplus/secret.env.new && '
                  'mv /var/local/kindleplus/secret.env.new /var/local/kindleplus/secret.env && chmod 600 /var/local/kindleplus/secret.env && '
                  'rm -f /tmp/s.enc && echo "ключи обновлены: $(cut -d= -f1 /var/local/kindleplus/secret.env | tr "\\n" " ")"'))
        delete("remote/files/secret.enc")
    buf = io.BytesIO()
    with tarfile.open(fileobj=buf, mode="w:gz") as tar:
        for name in ("bin", "config.sh", "upstart", "VERSION"):
            if (src / name).exists():
                tar.add(src / name, arcname=name)
    put("remote/files/kindleplus.tgz", buf.getvalue(), "update package")
    print(run(prefix="update-", script=
        'gh_get remote/files/kindleplus.tgz /tmp/kp.tgz && mkdir -p /mnt/us/kindleplus && '
        'tar -xzf /tmp/kp.tgz -C /mnt/us/kindleplus && rm -f /tmp/kp.tgz && '
        '(sleep 20; setsid sh /mnt/us/kindleplus/bin/install.sh >/dev/null 2>&1) & ; echo "распаковано, установка запущена"'))
    time.sleep(45)   # установка стартует через 20 с после ответа на команду
    print(run("tail -n 6 /mnt/us/kindleplus/install.log", timeout=300))


def cmd_snap(out_name: str = "kindle-now.png") -> None:
    """Снимок того, что сейчас на экране Kindle (ничего не рисуя)."""
    print(run('gzip -c /dev/fb0 > /tmp/fb.gz && gh_put /tmp/fb.gz remote/files/fb.gz screen; '
              '/var/local/kindleplus/bin/fbink -e > /tmp/fbinfo.txt; gh_put /tmp/fbinfo.txt remote/files/fbinfo.txt fbinfo; echo ok'))
    dbg = OUT / "remote"
    dbg.mkdir(parents=True, exist_ok=True)
    (dbg / "fb-final.raw").write_bytes(gzip.decompress(get("remote/files/fb.gz") or b""))
    (dbg / "fbinfo.txt").write_bytes(get("remote/files/fbinfo.txt") or b"")
    subprocess.run([sys.executable, str(ROOT / "tools" / "fb2png.py"), str(dbg), str(OUT / out_name)], check=True)


def cmd_screen() -> None:
    print(run(
        'lipc-set-prop com.lab126.powerd preventScreenSaver 1; '
        'sh /var/local/kindleplus/bin/sleepscreen.sh; '
        'gzip -c /dev/fb0 > /tmp/fb.gz && gh_put /tmp/fb.gz remote/files/fb.gz screen; '
        '/var/local/kindleplus/bin/fbink -e > /tmp/fbinfo.txt; gh_put /tmp/fbinfo.txt remote/files/fbinfo.txt fbinfo; '
        'cat /mnt/us/kindleplus/debug/errors.txt 2>/dev/null; echo готово'))
    dbg = OUT / "remote"
    dbg.mkdir(parents=True, exist_ok=True)
    (dbg / "fb-final.raw").write_bytes(gzip.decompress(get("remote/files/fb.gz") or b""))
    (dbg / "fbinfo.txt").write_bytes(get("remote/files/fbinfo.txt") or b"")
    subprocess.run([sys.executable, str(ROOT / "tools" / "fb2png.py"), str(dbg), str(OUT / "kindle-screen.png")], check=True)


def main() -> None:
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    what = sys.argv[1]
    if what == "run":
        print(run(" ".join(sys.argv[2:])))
    elif what == "queue":   # положить команду и не ждать: выполнится, когда Kindle проснётся
        cid = time.strftime("%Y%m%d-%H%M%S")
        put(f"remote/commands/{cid}.sh", " ".join(sys.argv[2:]).encode(), f"command {cid}")
        print(f"команда {cid} в очереди; результат появится в remote/results/{cid}.out")
    elif what == "push":
        cmd_push()
    elif what == "snap":
        cmd_snap()
    elif what == "screen":
        cmd_screen()
    elif what == "awake":
        on = len(sys.argv) < 3 or sys.argv[2] == "on"
        print(run(f"lipc-set-prop com.lab126.powerd preventScreenSaver {1 if on else 0}; echo ok"))
    else:
        sys.exit(__doc__)


if __name__ == "__main__":
    main()
