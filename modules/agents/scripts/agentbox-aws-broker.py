import os
import re
import shlex
import subprocess
import sys
import syslog
import time
from datetime import UTC, datetime

START = time.monotonic()
AWS_BIN = "@awsBin@"
CREDENTIALS_PATH = "/var/lib/agentbox-aws/credentials"
BROKER_HOME = "/var/lib/agentbox-aws-broker"
MAX_COMMAND_BYTES = 8192
MAX_ARGS = 20
INSTANCE_ID_RE = re.compile(r"^i-[0-9a-f]{8,17}$")
DESCRIBE_EC2 = {
    "describe-instances",
    "describe-instance-status",
    "describe-regions",
    "describe-availability-zones",
    "describe-vpcs",
    "describe-subnets",
    "describe-security-groups",
    "describe-key-pairs",
    "describe-volumes",
    "describe-snapshots",
}
START_STOP_EC2 = {"start-instances", "stop-instances"}
DESCRIBE_VALUE_FLAGS = {
    "--instance-ids",
    "--filters",
    "--output",
    "--query",
    "--max-results",
    "--next-token",
}
STS_VALUE_FLAGS = {"--output", "--query"}
START_STOP_VALUE_FLAGS = {"--instance-ids"}
VARIADIC_FLAGS = {"--instance-ids", "--filters"}
DENIED_FLAGS = {
    "--endpoint-url",
    "--profile",
    "--debug",
    "--no-sign-request",
    "--region",
    "--cli-input-json",
}
CREDENTIAL_KEYS = {
    "AWS_ACCESS_KEY_ID",
    "AWS_SECRET_ACCESS_KEY",
    "AWS_SESSION_TOKEN",
    "AWS_DEFAULT_REGION",
}
BLOCKED_URL_SCHEMES = ("file://", "fileb://", "http://", "https://")
try:
    syslog.openlog("agentbox-aws-broker", syslog.LOG_PID, syslog.LOG_DAEMON)
except OSError:
    pass


def stamp():
    return datetime.now(UTC).strftime("%Y-%m-%dT%H:%M:%SZ")


def elapsed_ms():
    return int((time.monotonic() - START) * 1000)


def safe_token(token):
    if token and re.fullmatch(r"[A-Za-z0-9_.-]+", token):
        return token
    return "unknown"


def emit_audit(line):
    print(line, file=sys.stderr)
    try:
        syslog.syslog(syslog.LOG_INFO, line)
    except OSError:
        pass


def reject(reason, verb, arg_count):
    line = (
        stamp()
        + " agentbox-aws-broker REJECT reason="
        + reason
        + " verb="
        + safe_token(verb)
        + " args="
        + str(arg_count)
    )
    emit_audit(line)
    sys.exit(2)


def audit(verb, arg_count, instance_ids, rc):
    ids = ",".join(instance_ids) if instance_ids else "-"
    line = (
        stamp()
        + " agentbox-aws-broker verb="
        + safe_token(verb)
        + " args="
        + str(arg_count)
        + " instances="
        + ids
        + " rc="
        + str(rc)
        + " ms="
        + str(elapsed_ms())
    )
    emit_audit(line)


def has_blocked_scheme(value):
    lowered = value.lower()
    return any(scheme in lowered for scheme in BLOCKED_URL_SCHEMES)


def has_control(text):
    return any(ord(ch) < 32 or ord(ch) == 127 for ch in text)


def load_credentials(verb, arg_count):
    try:
        with open(CREDENTIALS_PATH, encoding="utf-8") as handle:
            lines = handle.read().splitlines()
    except OSError:
        reject("credentials-unavailable", verb, arg_count)
    values = {}
    for line in lines:
        stripped = line.strip()
        if stripped == "" or stripped.startswith("#"):
            continue
        if "=" not in stripped:
            reject("credentials-malformed", verb, arg_count)
        key, value = stripped.split("=", 1)
        key = key.strip()
        value = value.strip()
        if key not in CREDENTIAL_KEYS:
            continue
        if len(value) >= 2 and value[0] == value[-1] and value[0] in ('"', "'"):
            value = value[1:-1]
        values[key] = value
    if not values.get("AWS_ACCESS_KEY_ID") or not values.get("AWS_SECRET_ACCESS_KEY"):
        reject("credentials-incomplete", verb, arg_count)
    return values


def main():
    raw = os.environ.get("SSH_ORIGINAL_COMMAND", "")
    if raw.strip() == "":
        reject("empty-command", "unknown", 0)
    if len(raw.encode("utf-8", "surrogateescape")) > MAX_COMMAND_BYTES:
        reject("command-too-large", "unknown", 0)
    if has_control(raw):
        reject("control-character", "unknown", 0)
    try:
        argv = shlex.split(raw, posix=True)
    except ValueError:
        reject("unparseable-command", "unknown", 0)
    if len(argv) > MAX_ARGS:
        reject("too-many-args", "unknown", len(argv))
    if any(has_control(arg) for arg in argv):
        reject("control-character", "unknown", len(argv))
    if argv and argv[0] == "aws":
        argv = argv[1:]
    arg_count = len(argv)
    if any(has_blocked_scheme(arg) for arg in argv):
        provisional_verb = "unknown"
        if len(argv) >= 2:
            provisional_verb = argv[0] + "." + argv[1]
        reject("blocked-url-scheme", provisional_verb, arg_count)
    if len(argv) < 2:
        reject("missing-verb", "unknown", arg_count)
    service = argv[0]
    operation = argv[1]
    verb = service + "." + operation
    is_sts = service == "sts" and operation == "get-caller-identity"
    is_describe = service == "ec2" and operation in DESCRIBE_EC2
    is_start_stop = service == "ec2" and operation in START_STOP_EC2
    if not (is_sts or is_describe or is_start_stop):
        reject("disallowed-verb", verb, arg_count)
    if is_sts:
        allowed_value_flags = STS_VALUE_FLAGS
        allowed_bool_flags = {"--no-paginate"}
    elif is_describe:
        allowed_value_flags = DESCRIBE_VALUE_FLAGS
        allowed_bool_flags = {"--no-paginate"}
    else:
        allowed_value_flags = START_STOP_VALUE_FLAGS
        allowed_bool_flags = set()
    rest = argv[2:]
    instance_ids = []
    index = 0
    while index < len(rest):
        token = rest[index]
        if not token.startswith("--"):
            if token.startswith("-") and token != "":
                reject("disallowed-flag", verb, arg_count)
            reject("unexpected-argument", verb, arg_count)
        if "=" in token:
            flag, attached = token.split("=", 1)
        else:
            flag = token
            attached = None
        if flag in DENIED_FLAGS:
            reject("denied-flag", verb, arg_count)
        if flag in allowed_bool_flags:
            if attached is not None:
                reject("boolean-flag-value", verb, arg_count)
            index += 1
            continue
        if flag not in allowed_value_flags:
            reject("disallowed-flag", verb, arg_count)
        values = []
        index += 1
        if attached is not None:
            if attached == "":
                reject("missing-flag-value", verb, arg_count)
            values.append(attached)
        elif index >= len(rest) or rest[index].startswith("-"):
            reject("missing-flag-value", verb, arg_count)
        else:
            values.append(rest[index])
            index += 1
        if flag in VARIADIC_FLAGS:
            while index < len(rest) and not rest[index].startswith("-"):
                values.append(rest[index])
                index += 1
        if any(value == "" for value in values):
            reject("empty-flag-value", verb, arg_count)
        if any(has_blocked_scheme(value) for value in values):
            reject("blocked-url-scheme", verb, arg_count)
        if flag == "--max-results" and not values[0].isdigit():
            reject("invalid-max-results", verb, arg_count)
        if flag == "--instance-ids":
            instance_ids.extend(values)
    if any(not INSTANCE_ID_RE.match(value) for value in instance_ids):
        reject("invalid-instance-id", verb, arg_count)
    if is_start_stop and not (1 <= len(instance_ids) <= 10):
        reject("instance-count", verb, arg_count)
    credentials = load_credentials(verb, arg_count)
    env = {
        "PATH": "/run/current-system/sw/bin",
        "HOME": BROKER_HOME,
        "AWS_EC2_METADATA_DISABLED": "true",
        "AWS_CONFIG_FILE": "/dev/null",
        "AWS_SHARED_CREDENTIALS_FILE": "/dev/null",
    }
    for key in CREDENTIAL_KEYS:
        if credentials.get(key):
            env[key] = credentials[key]
    try:
        proc = subprocess.run(
            [AWS_BIN] + argv,
            shell=False,
            check=False,
            stdin=subprocess.DEVNULL,
            timeout=120,
            env=env,
        )
    except subprocess.TimeoutExpired:
        audit(verb, arg_count, instance_ids if is_start_stop else [], 124)
        return 124
    except OSError:
        audit(verb, arg_count, instance_ids if is_start_stop else [], 127)
        return 127
    audit(verb, arg_count, instance_ids if is_start_stop else [], proc.returncode)
    return proc.returncode


if __name__ == "__main__":
    sys.exit(main())
