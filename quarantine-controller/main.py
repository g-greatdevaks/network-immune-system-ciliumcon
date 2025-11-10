from flask import Flask, request, jsonify
from kubernetes import client, config
import logging
import json

app = Flask(__name__)

logging.getLogger("werkzeug").setLevel(logging.ERROR)
logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s - QCONTROLLER - %(message)s",
    datefmt="%H:%M:%S",
)

try:
    config.load_incluster_config()
    logging.info("Initialization complete: In-Cluster Config loaded.")
except:
    pass

v1 = client.CoreV1Api()

TARGET_POD_PREFIX = "frontend"
ALLOWED_BINARIES = {
    "/bin/sleep",
    "/usr/bin/sleep",
    "/bin/busybox",
    "/bin/sh",
    "/usr/bin/sh",
    "/bin/cp",
    "/usr/bin/cp",
}
INTERACTIVE_SHELLS = {"/bin/bash", "/bin/sh", "/usr/bin/bash", "/usr/bin/sh"}
INTERNAL_DNS_SUFFIX = ".svc.cluster.local"


@app.route("/tetragon-hook", methods=["POST"])
def webhook():
    try:
        data = request.get_json(force=True, silent=True)
        if not data:
            return jsonify({"status": "ignored"}), 200

        event_body = data.get("process_exec") or data.get("process_kprobe") or {}
        process = event_body.get("process", {})
        parent = event_body.get("parent", {})

        binary = process.get("binary", "")
        arguments = process.get("arguments", "")
        parent_binary = parent.get("binary", "")

        pod_name = process.get("pod", {}).get("name", "")
        namespace = process.get("pod", {}).get("namespace", "")

        if pod_name.startswith(TARGET_POD_PREFIX):
            if binary:
                logging.info(
                    f"🔎 INSPECTING: '{binary}' (Parent: '{parent_binary}') Args: '{arguments}'"
                )

            if "curl" in binary:
                if INTERNAL_DNS_SUFFIX not in arguments:
                    logging.warning(
                        f"🔥 ANOMALY: Suspicious external call '{binary} {arguments}'"
                    )
                    quarantine_pod(namespace, pod_name)
                else:
                    if is_quarantined(namespace, pod_name):
                        logging.info(
                            f"🔒 BLOCKED: Quarantined pod attempted legitimate call '{binary} {arguments}'"
                        )
                    else:
                        logging.info(
                            f"✅ ALLOWED: Internal call '{binary} {arguments}'"
                        )

            elif parent_binary in INTERACTIVE_SHELLS and binary in ALLOWED_BINARIES:
                logging.warning(
                    f"🔒 EVASION BLOCKED: Shell '{parent_binary}' launched '{binary}'"
                )
                quarantine_pod(namespace, pod_name)

            elif binary not in ALLOWED_BINARIES and binary != "":
                logging.warning(f"🚫 BLOCKED: Binary '{binary}' not allowed")
                quarantine_pod(namespace, pod_name)

    except Exception as e:
        logging.error(f"❌ ERROR: {e}")

    return jsonify({"status": "processed"}), 200


def is_quarantined(ns, name):
    try:
        pod = v1.read_namespaced_pod(name, ns)
        return pod.metadata.labels.get("quarantine") == "true"
    except:
        return False


def quarantine_pod(ns, name):
    if is_quarantined(ns, name):
        return

    try:
        v1.patch_namespaced_pod(
            name, ns, {"metadata": {"labels": {"quarantine": "true"}}}
        )
        logging.info(f"🚧 QUARANTINED: {ns}/{name}")
    except:
        pass


if __name__ == "__main__":
    app.run(host="0.0.0.0", port=5000)

