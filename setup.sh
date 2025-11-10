#!/usr/bin/env bash
set -euo pipefail

# ==============================================
# CONFIGURATION (Defaults can be overridden by env vars).
# ==============================================
: "${GCP_PROJECT_ID:="ciliumcon-aks-prj-00"}"
: "${GCP_REGION:="us-west1"}"
: "${GAR_REPO_NAME:="ciliumcon-aks-images"}"
: "${IMAGE_TAG:="v0.14"}"

APP_DIR="quarantine-controller"
MANIFEST_DIR="manifests"
FULL_IMAGE_URL="${GCP_REGION}-docker.pkg.dev/${GCP_PROJECT_ID}/${GAR_REPO_NAME}/quarantine-controller:${IMAGE_TAG}"

echo "🚀 Starting KubeCon CiliumCon Demo Setup..."
echo "   - Project: ${GCP_PROJECT_ID}"
echo "   - Target Image: ${FULL_IMAGE_URL}"

# ==============================================
# STEP 1: BUILD & PUSH IMAGE.
# ==============================================
echo -e "\n📦 [1/2] Building and Pushing Controller Image..."
if [ ! -d "${APP_DIR}" ]; then
    echo "❌ Error: Directory '${APP_DIR}' not found. Are you in the repo root?"
    exit 1
fi

# Optional: Configure docker auth if needed (uncomment if running in fresh environment).
# gcloud auth configure-docker "${GCP_REGION}-docker.pkg.dev" --quiet

docker build --platform linux/amd64 -t "${FULL_IMAGE_URL}" "./${APP_DIR}"
docker push "${FULL_IMAGE_URL}"
echo "✅ Container Image successfully pushed."

# ==============================================
# STEP 2: GENERATE DYNAMIC MANIFEST.
# ==============================================
echo -e "\n📄 [2/2] Generating Kubernetes Manifests..."
mkdir -p "${MANIFEST_DIR}"

cat <<EOF > "${MANIFEST_DIR}/controller.yaml"
apiVersion: v1
kind: ServiceAccount
metadata:
  name: quarantine-sa
  namespace: kube-system
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRole
metadata:
  name: quarantine-patcher
rules:
- apiGroups: [""]
  resources: ["pods"]
  verbs: ["get", "patch"]
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: quarantine-binding
subjects:
- kind: ServiceAccount
  name: quarantine-sa
  namespace: kube-system
roleRef:
  kind: ClusterRole
  name: quarantine-patcher
  apiGroup: rbac.authorization.k8s.io
---
apiVersion: apps/v1
kind: Deployment
metadata:
  name: quarantine-controller
  namespace: kube-system
  labels:
    app: quarantine-controller
spec:
  replicas: 1
  selector:
    matchLabels:
      app: quarantine-controller
  template:
    metadata:
      labels:
        app: quarantine-controller
    spec:
      serviceAccountName: quarantine-sa
      securityContext:
        runAsNonRoot: true
        runAsUser: 1001
      containers:
      - name: controller
        image: ${FULL_IMAGE_URL}
        imagePullPolicy: Always
        ports:
        - containerPort: 5000
        securityContext:
          allowPrivilegeEscalation: false
          capabilities:
            drop: ["ALL"]
---
apiVersion: v1
kind: Service
metadata:
  name: quarantine-svc
  namespace: kube-system
spec:
  selector:
    app: quarantine-controller
  ports:
    - port: 80
      targetPort: 5000
EOF

echo "✅ Generated ${MANIFEST_DIR}/controller.yaml"
echo -e "\n🎉 Setup Complete! You can now deploy the demo. The Frontend, Backend Stub Service, Quarantine Controller, Tracing Policy, and the Cilium Network Policy should be applied in one Kubernetes Cluster, whereas the Backend Deployment and Service should be deployed in the second Kubernetes Cluster."
