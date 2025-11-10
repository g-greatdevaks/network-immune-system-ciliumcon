# KubeCon CiliumCon NA 2025: The Network's Immune System

This repository contains the demonstration code and manifests for the KubeCon CiliumCon North America 2025 talk: **"[Containing Wildfires in a Sprawling Multi-Cluster Network: The Network's Immune System](https://sched.co/28D1Y)"**.

It demonstrates a closed-loop security response system that transforms a passive network into an active immune system using Cilium, Tetragon, and a custom automation controller.

## Overview

Traditional security relies on manual incident response, which is often too slow to stop lateral movement. This demo introduces a multi-layered automated defense:

1.  **The Reflex (Tetragon):** A kernel-level `TracingPolicy` that executes in milliseconds to instantly neutralize known, high-confidence threats (e.g., accessing unauthorized external domains).
2.  **The Brain (Quarantine Controller):** A custom controller that analyzes behavioral context to catch advanced evasion attempts that bypass simple signature-based reflexes. It provides lasting containment by "shrink-wrapping" the compromised workload with a Cilium Network Policy.

### Disclaimer: Platform Agnostic

> While this demonstration is built and documented using **Google Cloud Platform (GKE)** and **Google Artifact Registry (GAR)** for ease of reproduction, the underlying architectural patterns—using eBPF for detection (Tetragon) and enforcement (Cilium)—are platform-agnostic. They can be adapted to run on any cloud provider or On-Premise Kubernetes environment that supports Cilium. It should be noted that running the shown demo setup will incur cost.

---

## Prerequisites

To reproduce this demo, the following tools must be installed on the operator's workstation:

* [Google Cloud CLI (`gcloud`)](https://cloud.google.com/sdk/docs/install) - For provisioning GKE infrastructure (if using GCP).
* [`kubectl`](https://kubernetes.io/docs/tasks/tools/) - For interacting with the Kubernetes API.
* [`helm`](https://helm.sh/docs/intro/install/) - Required for installing Tetragon.
* [Docker Desktop](https://docs.docker.com/get-docker/) or equivalent - For building and pushing the controller image.
* [Cilium CLI](https://docs.cilium.io/en/stable/gettingstarted/k8s-install-default/#install-the-cilium-cli) - For installing and managing Cilium and Hubble.

---

## Installation Guide

### Phase 1: Infrastructure Setup (GCP Example)

This guide assumes two Kubernetes clusters: **West** (Attacker/Victim) and **East** (Internal Backend).

1.  **Provision Clusters:**
    Create two GKE Standard clusters in different regions (e.g., `us-west1` and `us-east1`).
    * **Critical:** Ensure Dataplane V2 is *disabled* (`--no-enable-dataplane-v2`) to allow installation of standard open-source Cilium.
    * *Tip:* Rename the kubeconfig contexts to `gke-west` and `gke-east` for ease of use.

2.  **Install Cilium & Enable Cluster Mesh:**
    Install Cilium with unique cluster IDs and enable the mesh interfaces.

    ```bash
    # 1. Install on West (ID 1)
    cilium install --context gke-west --version 1.18.3 \
      --set cluster.name=gke-west \
      --set cluster.id=1 \
      --set ipam.mode=kubernetes \
      --set hubble.relay.enabled=true \
      --set hubble.ui.enabled=true
    cilium clustermesh enable --context gke-west --service-type LoadBalancer

    # 2. Install on East (ID 2)
    cilium install --context gke-east --version 1.18.3 \
      --set cluster.name=gke-east \
      --set cluster.id=2 \
      --set ipam.mode=kubernetes \
      --set hubble.relay.enabled=true \
      --set hubble.ui.enabled=true
    cilium clustermesh enable --context gke-east --service-type LoadBalancer
    ```
    *> **Wait** until the `clustermesh-apiserver` service in both clusters has an external IP before proceeding.*

3.  **Synchronize Certificate Authority (CA):**
    For mTLS to work across clusters, they must share a root CA. The CA from the cluster in West should be exported and applied to the cluster in East.

    ```bash
    # 1. Extract CA from the cluster in West.
    kubectl get secret -n kube-system cilium-ca --context gke-west -o yaml > cilium-ca.yaml

    # 2. Sanitize the secret (remove unique metadata).
    # Note: For standard Linux, remove the empty '' argument from sed -i.
    sed -i '' '/creationTimestamp:/d' cilium-ca.yaml
    sed -i '' '/resourceVersion:/d' cilium-ca.yaml
    sed -i '' '/uid:/d' cilium-ca.yaml

    # 3. Apply the CA to the cluster in East and restart Cilium to pick up the new CA.
    kubectl apply -f cilium-ca.yaml --context gke-east
    kubectl delete pod -n kube-system -l k8s-app=cilium --context gke-east
    ```

4.  **Connect Clusters:**
    Establish the mesh connection.
    ```bash
    cilium clustermesh connect --context gke-west --destination-context gke-east

    # Verify connection.
    cilium clustermesh status --context gke-west --wait
    ```

5.  **Install Tetragon:**
    Deploy Tetragon into the `kube-system` namespace of the **West** cluster (the active defense cluster).
    ```bash
    helm repo add cilium [https://helm.cilium.io/](https://helm.cilium.io/)
    helm repo update
    helm install tetragon cilium/tetragon -n kube-system --kube-context gke-west
    ```

### Phase 2: Deploying the Immune System

1.  **Configure Environment:**
    Export the necessary variables for the GCP environment in the terminal:
    ```bash
    export GCP_PROJECT_ID="gcp-project-id"
    export GCP_REGION="us-west1"
    export GAR_REPO_NAME="gar-repo-name" # Name of the Google Artifact Registry (GAR) Container Image Repository.
    ```

2.  **Build and Deploy Controller:**
    Update the required variables in the provided setup script and run the same. This will build the Python controller image, push it to the container registry, and generate the Kubernetes manifests with the correct image tags.
    ```bash
    ./setup.sh
    ```

3.  **Apply Manifests:**
    Deploy the components to the appropriate clusters.
    * **West Cluster (Active Defense):**
        ```bash
        kubectl apply -f manifests/vaccine.yaml --context gke-west
        kubectl apply -f manifests/controller.yaml --context gke-west
        kubectl apply -f manifests/frontend.yaml --context gke-west

        # Stub service for DNS resolution of remote backend.
        kubectl apply -f manifests/backend-service-stub.yaml --context gke-west
        ```
    * **East Cluster (Remote Backend):**
        ```bash
        kubectl apply -f manifests/backend.yaml --context gke-east
        ```

---

## User Guide: Reproducing the Demo

This section details the step-by-step flow to demonstrate the "Reflex vs. Brain" capabilities.

### 1. Pre-Flight Visibility

The architecture relies on a "Nerve Conduit" to pipe Tetragon JSON events from the secure kernel stream to the user-space controller.

1.  **Start Controller Logs (Terminal 1):**
    Monitor the decision-making engine.
    ```bash
    kubectl logs -f -n kube-system -l app=quarantine-controller --context gke-west
    ```

2.  **Establish Nerve Conduit (Terminal 2 - Background):**
    Keep this running throughout the demo.
    ```bash
    # Open port-forward to the controller service.
    kubectl port-forward -n kube-system svc/quarantine-svc 5000:80 --context gke-west &
    
    sleep 5

    # Pipe Tetragon events to the controller.
    # Uses IFS= read -r to prevent corruption of complex JSON events.
    kubectl logs -n kube-system -l app.kubernetes.io/name=tetragon -c export-stdout -f --context gke-west | \
    grep --line-buffered "^{" | \
    while IFS= read -r line; do
       curl -s -X POST -H "Content-Type: application/json" -d "$line" http://localhost:5000/tetragon-hook > /dev/null
    done &
    ```

3.  **Open Attacker Console (Terminal 3):**
    This is where all attack scenarios will be executed.

### 2. Visualization and Monitoring

Enhance visibility by setting up real-time monitoring tools.

1.  **Launch Hubble UI (Browser):**
    Visualize network flows and policy verdicts in real-time.
    ```bash
    cilium hubble ui --context gke-west
    ```
    * Open `http://localhost:12000` in the browser.
    * Select the `demo` namespace from the top-left dropdown menu.

2.  **Start Label Watcher (Terminal 4):**
    Observe the exact moment the quarantine label is applied to the Pod.
    ```bash
    watch -n 0.1 "kubectl get pod -n demo -l app=frontend --show-labels --context gke-west"
    ```

### 3. Demo Scenarios

**Open Attacker Console (Terminal 3):**
Set a variable for the target pod to make subsequent commands easy to copy-paste.
```bash
export POD=$(kubectl get pod -n demo -l app=frontend -o jsonpath="{.items[0].metadata.name}" --context gke-west)
```

#### Scenario A: Baseline Health
Verify that cross-cluster traffic works under normal conditions. Show that the network is currently wide open. The attacker can reach internal services AND exfiltrate data to the public internet.
```bash
kubectl exec -it -n demo $POD --context gke-west -- curl -s backend-global.demo.svc.cluster.local
```
*Expected Result:* Successful HTTP response from Nginx (`backend-global`).

*Hubble Observation:* Green flows appear from `frontend` to `backend-global`.

> **Note:** It should be noted that an attacker can do data exfiltration unless some security measures are enforced, as shown below.

```bash
kubectl exec -it -n demo $POD --context gke-west -- curl -I https://www.example.com
# Result: HTTP/2 200 (Success! Data exfiltrated.).
```


#### Scenario B: The Reflex (Tetragon Blocking)
Demonstrate instant, millisecond-level blocking of known malicious indicators using `TracingPolicy`.

1. **Activate the Reflex:**
    Apply the Tetragon policy to the West cluster.
    ```bash
    kubectl apply -f manifests/reflex.yaml --context gke-west
    ```
2. **Execute Attack:** Attempt exfiltration.
    ```bash
    kubectl exec -it -n demo $POD --context gke-west -- curl -I https://www.example.com
    ```
*Expected Result:* Immediate termination with `exit code 137` (SIGKILL). The process is stopped by the kernel before it can open a network connection.

*Hubble Observation:* No flows generated (process died before network activity).

#### Scenario C: Advanced Evasion (Behavioral Quarantine)
Demonstrate how attackers can bypass simple signature-based detection by leveraging authorized system binaries (e.g., substituting `curl` with `sleep` and executing it via an interactive shell).

```bash
# 1. Execute Evasion Attack.
kubectl exec -it -n demo $POD --context gke-west -- /bin/sh -c "cp /usr/bin/curl /bin/sleep && /bin/sleep -I https://www.example.com"
```
*Expected Result:* The command will hang indefinitely.

*Observation (Terminal 1):* The controller detects the anomalous parent process (`/bin/sh` launching `/bin/sleep`) and applies the quarantine label.

*Label Watcher (Terminal 4):* The `quarantine=true` label appears on the Pod.

#### Scenario D: Verification of Containment
Prove that the compromised Pod is now fully isolated from the network.
```bash
# Attempt legitimate lateral movement again.
kubectl exec -it -n demo $POD --context gke-west -- curl -m 2 backend-global.demo.svc.cluster.local
```
*Expected Result:* Connection timeout. The CiliumClusterwideNetworkPolicy has successfully "shrink-wrapped" the compromised workload.

*Hubble Observation:* New flows from `frontend` to `backend-global` are `RED`, indicating `Verdict: DROPPED (Policy)`.

---

## Authors
Anmol Krishan Sachdeva</br>
[LinkedIn@greatdevaks](https://www.linkedin.com/in/greatdevaks) | [Twitter@greatdevaks](https://www.twitter.com/greatdevaks)

Paras Mamgain</br>
[LinkedIn@parasmamgain](https://www.linkedin.com/in/parasmamgain) | [Twitter@mamgainparas](https://www.twitter.com/mamgainparas)

---

## Slide Deck
[Slide Deck](./KubeCon_CiliumCon_2025_Network_Immune_System.pdf)

---

## Disclaimer
- The content and views presented during the session are authors' own and not of any organizations they are associated with or employed at.
- Some images used in the presentation might be generated with the assistance of artificial intelligence. Such illustrative representations might not convey accurate or factually correct information.
- **The code shown in this repository is for illustration and educational purposes only.**
    - The code is not production-grade; error handling, security, and scalability are not fully addressed.