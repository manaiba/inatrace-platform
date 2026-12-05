"""A disposable INATrace stack for the real ``backup.sh`` and ``restore.sh``.

The scripts run unmodified from a copy of the engine's deployment files in a
run-owned directory: a unique Compose project, a fake ``.env`` and an override
that keeps the edge services out and publishes the backend on loopback only.
``check()`` refuses to touch anything that does not look like that target.

MySQL starts from the workspace mock SQL; PostgreSQL starts from a sanitized
``pg_dump`` of an equivalent synthetic scenario. The backup/restore behaviour
is the same for both engines; only the seed and the SQL client differ.
"""

from __future__ import annotations

import gzip
import io
import json
import os
import secrets
import shutil
import socket
import subprocess
import tarfile
import tempfile
import time
import urllib.error
import urllib.request
from dataclasses import dataclass
from pathlib import Path

PREFIX = "inatrace-backup-test-"
ROOT = Path(__file__).resolve().parents[1]
SERVER = ROOT / "deploy" / "server"
POSTGRESQL = ROOT / "deploy" / "postgresql"
FIXTURES = Path(__file__).resolve().parent / "fixtures"
MARKER = "TARGET"
ENGINES = ("mysql", "postgresql")

BACKEND_IMAGE = os.environ.get("INATRACE_BACKUP_BACKEND_IMAGE", "ghcr.io/agstack/inatrace-backend-dev")
BACKEND_VERSION = os.environ.get("INATRACE_BACKUP_BACKEND_VERSION", "edge")
FRONTEND_IMAGE = os.environ.get("INATRACE_BACKUP_FRONTEND_IMAGE", "ghcr.io/agstack/inatrace-frontend-dev")
FRONTEND_VERSION = os.environ.get("INATRACE_BACKUP_FRONTEND_VERSION", "edge")


class Refused(RuntimeError):
    """The resolved Compose target is not the disposable one this test owns."""


@dataclass(frozen=True)
class Target:
    directory: Path
    server: Path
    project: str
    backend_port: int
    engine: str

    @property
    def db_service(self) -> str:
        return "postgres" if self.engine == "postgresql" else "mysql"


def free_port() -> int:
    with socket.socket() as opened:
        opened.bind(("127.0.0.1", 0))
        return opened.getsockname()[1]


def prepare(directory: Path | None = None, engine: str = "mysql") -> Target:
    """Copy the engine's deployment files into a run-owned directory and fake settings."""
    if engine not in ENGINES:
        raise ValueError(f"unknown engine {engine}")
    base = Path(directory or tempfile.mkdtemp(prefix=PREFIX))
    server = base / "server"
    server.mkdir(parents=True, exist_ok=True)
    for name in ("compose.yaml", "backup.sh", "restore.sh", "backend.properties", "Caddyfile"):
        shutil.copy(SERVER / name, server / name)
    shutil.copytree(SERVER / "caddy", server / "caddy", dirs_exist_ok=True)
    if engine == "postgresql":
        for name in ("compose.yaml", "backend.properties"):
            shutil.copy(POSTGRESQL / name, server / name)
    (server / "backend.local.properties").write_text(
        "# Test-only: no external calls while the disposable stack runs.\n"
        "INATrace.currency.autoUpdate.enabled = false\n"
        "INATrace.mail.sendingEnabled = false\n")
    project = PREFIX + secrets.token_hex(4)
    port = free_port()
    (server / ".env").write_text(
        "INATRACE_SITE=127.0.0.1\n"
        "INATRACE_ENVIRONMENT=DEV\n"
        f"INATRACE_DATABASE={engine}\n"
        f"INATRACE_BACKEND_IMAGE={BACKEND_IMAGE}\n"
        f"INATRACE_BACKEND_VERSION={BACKEND_VERSION}\n"
        f"INATRACE_FRONTEND_IMAGE={FRONTEND_IMAGE}\n"
        f"INATRACE_FRONTEND_VERSION={FRONTEND_VERSION}\n"
        f"INATRACE_DB_PASSWORD={secrets.token_hex(16)}\n"
        f"INATRACE_DB_ROOT_PASSWORD={secrets.token_hex(16)}\n"
        f"INATRACE_JWT_KEY={secrets.token_hex(32)}\n"
        "INATRACE_BACKUP_DAYS=7\n"
        "INATRACE_MAIL_ENABLED=false\n")
    (server / "compose.override.yaml").write_text(
        "services:\n"
        "  caddy:\n"
        "    profiles: [backup-test-disabled]\n"
        "    ports: []\n"
        "  frontend:\n"
        "    profiles: [backup-test-disabled]\n"
        "  backend:\n"
        "    ports:\n"
        f"      - \"127.0.0.1:{port}:8080\"\n")
    (base / MARKER).write_text(project + "\n")
    return Target(directory=base, server=server, project=project, backend_port=port, engine=engine)


def environment(target: Target) -> dict:
    return {**os.environ, "COMPOSE_PROJECT_NAME": target.project}


def compose(target: Target, *args: str, input: str | None = None,
            timeout: int = 900) -> subprocess.CompletedProcess:
    return subprocess.run(["docker", "compose", *args], cwd=target.server, env=environment(target),
                          input=input, capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=timeout)


def compose_bytes(target: Target, *args: str, input: bytes, timeout: int = 300) -> subprocess.CompletedProcess:
    return subprocess.run(["docker", "compose", *args], cwd=target.server, env=environment(target),
                          input=input, capture_output=True, timeout=timeout)


def resolved(target: Target) -> dict:
    done = compose(target, "config", "--format", "json")
    if done.returncode:
        raise Refused(f"docker compose config failed: {done.stderr.strip()}")
    return json.loads(done.stdout)


def problems(target: Target, config: dict) -> list[str]:
    """Everything that separates this target from a disposable backup-test stack."""
    found = []
    marker = target.directory / MARKER
    if not marker.is_file() or marker.read_text().strip() != target.project:
        found.append(f"the run directory has no {MARKER} naming project {target.project}")
    if not target.project.startswith(PREFIX):
        found.append(f"project {target.project} does not use the {PREFIX} prefix")
    if config.get("name") != target.project:
        found.append(f"Compose resolved project {config.get('name')}, not {target.project}")
    for key, volume in (config.get("volumes") or {}).items():
        if volume.get("external"):
            found.append(f"volume {key} is external")
        elif not str(volume.get("name", "")).startswith(f"{target.project}_"):
            found.append(f"volume {key} is {volume.get('name')}, not owned by {target.project}")
    disabled = {"backup-test-disabled", "monitoring"}
    for name, service in (config.get("services") or {}).items():
        if disabled & set(service.get("profiles") or []):
            continue
        if service.get("privileged"):
            found.append(f"service {name} is privileged")
        if service.get("network_mode") == "host":
            found.append(f"service {name} uses the host network")
        image = str(service.get("image", ""))
        if ":" not in image.rsplit("/", 1)[-1]:
            found.append(f"service {name} image {image} is not pinned to a tag")
        for mount in service.get("volumes") or []:
            if mount.get("type") == "bind":
                source = Path(mount.get("source", "")).resolve()
                if not source.is_relative_to(target.directory.resolve()):
                    found.append(f"service {name} binds {source}, outside {target.directory}")
        for published in service.get("ports") or []:
            if published.get("host_ip") not in ("127.0.0.1", "::1"):
                found.append(f"service {name} publishes on {published.get('host_ip') or 'all interfaces'}")
            if int(published.get("published", 0)) != target.backend_port:
                found.append(f"service {name} publishes {published.get('published')}, not {target.backend_port}")
    return found


def check(target: Target, config: dict | None = None) -> None:
    """Refuse the target unless every rule holds; call before any destructive phase."""
    found = problems(target, config if config is not None else resolved(target))
    if found:
        raise Refused("; ".join(found))


def up_database(target: Target, timeout: int = 600) -> None:
    done = compose(target, "up", "-d", "--wait", target.db_service, timeout=timeout)
    if done.returncode:
        raise RuntimeError(f"the database did not start:\n{done.stdout}\n{done.stderr}")


def up_backend(target: Target, timeout: int = 900) -> None:
    done = compose(target, "up", "-d", "--wait", "backend", timeout=timeout)
    if done.returncode:
        raise RuntimeError(f"the backend did not start:\n{done.stdout}\n{done.stderr}")


def start(target: Target) -> None:
    check(target)
    up_database(target)
    if target.engine == "mysql":
        # The backend creates the schema first; the mock SQL only inserts data.
        up_backend(target)
        seed(target)
    else:
        # The dump contains the schema and data; the backend starts on top of it.
        seed(target)
        up_backend(target)
    if not backend_healthy(target):
        raise RuntimeError("the backend did not become healthy")


def down(target: Target) -> None:
    """Remove the containers and the volumes created for this run."""
    check(target)
    compose(target, "down", "-v", "--remove-orphans")


def backend_healthy(target: Target, minutes: int = 6) -> bool:
    deadline = time.monotonic() + minutes * 60
    while time.monotonic() < deadline:
        identifier = compose(target, "ps", "-q", "backend").stdout.strip()
        if identifier:
            state = subprocess.run(["docker", "inspect", "--format", "{{.State.Health.Status}}", identifier],
                                   capture_output=True, text=True, encoding="utf-8", errors="replace").stdout.strip()
            if state == "healthy":
                return True
        time.sleep(2)
    return False


def sql(target: Target, statement: str) -> list[list[str]]:
    """Rows (tab separated) of a query against the disposable database."""
    if target.engine == "postgresql":
        done = compose(target, "exec", "-T", "postgres", "sh", "-c",
                       'exec psql -X -q -A -t -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"',
                       input=statement)
    else:
        done = compose(target, "exec", "-T", "-u", "mysql", "mysql", "sh", "-c",
                       'exec mysql -uroot -p"$MYSQL_ROOT_PASSWORD" -N inatrace',
                       input=statement)
    if done.returncode:
        raise RuntimeError(f"SQL failed: {statement}\n{done.stderr}")
    separator = "|" if target.engine == "postgresql" else "\t"
    return [line.split(separator) for line in done.stdout.splitlines() if line]


def run_script(target: Target, name: str, *args: str, timeout: int = 300) -> subprocess.CompletedProcess:
    return subprocess.run([str(target.server / name), *args], cwd=target.server, env=environment(target),
                          capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=timeout)


def seed(target: Target) -> None:
    """Load the engine's scenario and stream its storage files into the volume."""
    check(target)
    if target.engine == "postgresql":
        done = compose(target, "exec", "-T", "postgres", "sh", "-c",
                       'exec psql -q -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB"',
                       input=(FIXTURES / "postgresql" / "database.sql").read_text())
        if done.returncode:
            raise RuntimeError(f"loading the PostgreSQL scenario failed:\n{done.stderr}")
    else:
        for name in ("seed.sql", "processing.sql", "public.sql"):
            done = compose(target, "exec", "-T", "-u", "mysql", "mysql", "sh", "-c",
                           'exec mysql -uroot -p"$MYSQL_ROOT_PASSWORD" inatrace',
                           input=(FIXTURES / "mysql" / name).read_text())
            if done.returncode:
                raise RuntimeError(f"loading {name} failed:\n{done.stderr}")
    buffer = io.BytesIO()
    with tarfile.open(fileobj=buffer, mode="w:gz") as archive:
        for path in sorted((FIXTURES / "storage").rglob("*")):
            if path.is_file():
                archive.add(path, arcname=str(path.relative_to(FIXTURES / "storage")))
    done = compose_bytes(target, "run", "--rm", "-T", "--no-deps", "tools",
                         "tar", "-C", "/data/storage", "-xzf", "-", input=buffer.getvalue())
    if done.returncode:
        raise RuntimeError(f"seeding the uploads failed: {done.stderr.decode()}")


def uploads(target: Target) -> dict[str, str]:
    """Path -> sha256 for every file in the storage volume."""
    done = compose(target, "run", "--rm", "-T", "--no-deps", "tools", "sh", "-c",
                   "cd /data/storage && find . -type f -print0 | sort -z | xargs -0 -r sha256sum")
    if done.returncode:
        raise RuntimeError(f"listing the uploads failed: {done.stderr}")
    return {line.split("  ", 1)[1]: line.split("  ", 1)[0] for line in done.stdout.splitlines() if "  " in line}


def snapshot(target: Target) -> dict:
    """The logical database and file state a restore has to bring back exactly."""
    tables = {
        "User": "User", "Company": "Company", "CompanyUser": "CompanyUser",
        "UserCustomer": "UserCustomer", "Plot": "Plot", "StockOrder": "StockOrder",
        "Payment": "Payment", "ProcessingOrder": "ProcessingOrder",
        "Transaction": "Transaction", "Document": "Document", "ProductLabel": "ProductLabel",
    }
    if target.engine == "postgresql":
        tables = {name: name.lower() for name in tables}
        tables["User"] = '"User"'
    counts = {name: int(sql(target, f"SELECT COUNT(*) FROM {table};")[0][0])
              for name, table in tables.items()}
    company = sql(target, f"SELECT name FROM {tables['Company']} ORDER BY id LIMIT 1;")[0][0]
    schema = sql(target, "SELECT MAX(version) FROM schema_version;")[0][0]
    return {"company": company, "counts": counts, "schema": schema, "uploads": uploads(target)}


def api(target: Target, path: str, payload: dict | None = None) -> tuple[int, bytes]:
    """Call the backend over loopback, as the browser reaches it."""
    data = json.dumps(payload).encode() if payload is not None else None
    request = urllib.request.Request(
        f"http://127.0.0.1:{target.backend_port}{path}", data=data,
        method="POST" if data is not None else "GET",
        headers={"Content-Type": "application/json"} if data is not None else {})
    try:
        with urllib.request.urlopen(request, timeout=30) as answer:
            return answer.status, answer.read()
    except urllib.error.HTTPError as error:
        return error.code, error.read()


def login(target: Target, email: str, password: str = "password"):
    """An authenticated session for the scenario's company administrator."""
    import requests  # the smoke group; unit tests never take this path
    session = requests.Session()
    response = session.post(f"http://127.0.0.1:{target.backend_port}/api/user/login",
                            json={"username": email, "password": password}, timeout=30)
    if response.status_code != 200:
        raise RuntimeError(f"login as {email} answered {response.status_code}: {response.text[:200]}")
    return session


def upload_document(target: Target, session) -> dict:
    """Upload a small file through the application and return its stored key."""
    name = f"backup-test-{secrets.token_hex(4)}.bin"
    content = secrets.token_bytes(4096)
    response = session.post(f"http://127.0.0.1:{target.backend_port}/api/common/document",
                            files={"file": (name, content, "application/octet-stream")}, timeout=30)
    if response.status_code != 200:
        raise RuntimeError(f"upload answered {response.status_code}: {response.text[:200]}")
    table = "document" if target.engine == "postgresql" else "Document"
    column = "storagekey" if target.engine == "postgresql" else "storageKey"
    rows = sql(target, f"SELECT {column} FROM {table} WHERE name='{name}';")
    if not rows:
        raise RuntimeError(f"the uploaded document {name} was not persisted")
    return {"name": name, "content": content, "key": rows[0][0]}


def scenario(target: Target) -> dict:
    """The seeded scenario's administrator, company and published label."""
    user = '"User"' if target.engine == "postgresql" else "User"
    company = "company" if target.engine == "postgresql" else "Company"
    label = "productlabel" if target.engine == "postgresql" else "ProductLabel"
    email = sql(target, f"SELECT email FROM {user} WHERE status='ACTIVE' ORDER BY id LIMIT 1;")[0][0]
    name = sql(target, f"SELECT name FROM {company} ORDER BY id LIMIT 1;")[0][0]
    label_uuid, title = sql(target, f"SELECT uuid, title FROM {label} WHERE status='PUBLISHED' ORDER BY id LIMIT 1;")[0]
    return {"email": email, "password": "password", "company": name,
            "label": label_uuid, "title": title}


def label_is_public(target: Target, uuid: str) -> bool:
    status, _ = api(target, f"/api/public/product/label/{uuid}")
    return status == 200


def write_feedback(target: Target, uuid: str, text: str) -> int:
    """A genuine anonymous write the application accepts."""
    status, _ = api(target, f"/api/public/product/label/feedback/{uuid}",
                    {"type": "PRAISE", "email": "backup-test@example.org", "feedback": text,
                     "gdprConsent": True, "privacyPolicyConsent": True, "termsOfUseConsent": True})
    return status


def feedback_rows(target: Target, text: str) -> int:
    table = "productlabelfeedback" if target.engine == "postgresql" else "ProductLabelFeedback"
    return int(sql(target, f"SELECT COUNT(*) FROM {table} WHERE feedback = '{text}';")[0][0])


def mutate(target: Target) -> dict:
    """Change the recorded state in the three ways a restore must undo."""
    token = secrets.token_hex(4)
    company = f"mutated {token}"
    feedback = f"written after the backup {token}"
    table = "company" if target.engine == "postgresql" else "Company"
    sql(target, f"UPDATE {table} SET name = '{company}' WHERE id = 1;")
    write_feedback(target, scenario(target)["label"], feedback)
    compose(target, "run", "--rm", "-T", "--no-deps", "tools", "sh", "-c",
            f"printf '{token}' > /data/storage/GENERAL/post-backup-{token}.txt")
    return {"company": company, "feedback": feedback, "extra": f"./GENERAL/post-backup-{token}.txt"}


def stamps(target: Target) -> list[str]:
    return sorted(path.name.removesuffix("-db.sql.gz")
                  for path in (target.server / "backups").glob("*-db.sql.gz"))


def backup(target: Target) -> str:
    """Run backup.sh and return the stamp it published, even within the same second."""
    check(target)
    before = set(stamps(target))
    while True:
        done = run_script(target, "backup.sh")
        if done.returncode:
            raise RuntimeError(f"backup.sh failed:\n{done.stdout}\n{done.stderr}")
        published = sorted(set(stamps(target)) - before)
        if published:
            return published[-1]
        before = set(stamps(target))
        time.sleep(1.1)


def restore(target: Target, stamp: str) -> subprocess.CompletedProcess:
    """Refuse a foreign target before restore.sh can stop the backend or drop the database."""
    check(target)
    return run_script(target, "restore.sh", stamp)


def valid_pair(target: Target, stamp: str) -> list[str]:
    """Why the published pair is not readable, if it is not; empty when it is."""
    db = target.server / "backups" / f"{stamp}-db.sql.gz"
    storage = target.server / "backups" / f"{stamp}-storage.tar.gz"
    found = []
    for path in (db, storage):
        if not path.is_file():
            found.append(f"{path.name} is missing")
        elif path.stat().st_size == 0:
            found.append(f"{path.name} is empty")
    if not found:
        try:
            gzip.decompress(db.read_bytes())
        except OSError as error:
            found.append(f"{db.name} is not valid gzip: {error}")
        try:
            with tarfile.open(storage, "r:gz") as archive:
                archive.getnames()
        except (OSError, tarfile.TarError) as error:
            found.append(f"{storage.name} is not a readable tar.gz: {error}")
    return found


def manifest(target: Target) -> dict:
    """What a recorded run has to carry: the exact images and their digests."""
    images = {}
    for service in (resolved(target).get("services") or {}).values():
        image = service["image"]
        inspected = subprocess.run(
            ["docker", "image", "inspect", image, "--format", "{{.Id}}|{{join .RepoDigests \",\"}}"],
            capture_output=True, text=True, encoding="utf-8", errors="replace")
        identifier, _, digests = inspected.stdout.strip().partition("|")
        images[image] = {"id": identifier, "digests": digests.split(",") if digests else []}
    return {"project": target.project, "engine": target.engine,
            "compose": str(target.server / "compose.yaml"), "images": images}
