<#
.SYNOPSIS
    Configures NetworkPolicy and mTLS/HTTPS scheduler-to-Chrono transport on kind-chrono-part3.
#>

[CmdletBinding()]
param(
    [string]$ClusterName = "chrono-part3",
    [string]$Namespace = "chrono-system",
    [string]$Deployment = "chrono-placement-webhook",
    [string]$ServiceName = "chrono-placement-webhook"
)

$ErrorActionPreference = "Stop"
$Context = "kind-$ClusterName"
$ControlPlane = "${ClusterName}-control-plane"

function Invoke-Kube {
    param([string[]]$KubeArgs)
    $prev = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $out = @(& kubectl.exe --context $Context @KubeArgs 2>&1)
        $rc = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $prev
    }
    if ($rc -ne 0) {
        throw "kubectl $($KubeArgs -join ' ') failed ($rc): $($out -join "`n")"
    }
    return ($out -join "`n")
}

function Invoke-Doc {
    param([string[]]$DocArgs)
    $prev = $ErrorActionPreference
    $ErrorActionPreference = "Continue"
    try {
        $out = @(& docker.exe @DocArgs 2>&1)
        $rc = $LASTEXITCODE
    }
    finally {
        $ErrorActionPreference = $prev
    }
    if ($rc -ne 0) {
        throw "docker $($DocArgs -join ' ') failed ($rc): $($out -join "`n")"
    }
    return ($out -join "`n")
}

Write-Host "[1/5] Discovering Service ClusterIP and live image..."
$svcIp = (Invoke-Kube @("-n",$Namespace,"get","svc",$ServiceName,"-o","jsonpath={.spec.clusterIP}")).Trim()
if (-not $svcIp -or $svcIp -eq "None") { throw "Service $Namespace/$ServiceName has no ClusterIP." }
$liveImage = (Invoke-Kube @("-n",$Namespace,"get","deployment",$Deployment,"-o","jsonpath={.spec.template.spec.containers[0].image}")).Trim()
Write-Host "Service ClusterIP: $svcIp | Image: $liveImage"

Write-Host "[2/5] Applying NetworkPolicy in $Namespace..."
$netpolYaml = @"
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata:
  name: chrono-placement-webhook-netpol
  namespace: $Namespace
spec:
  podSelector:
    matchLabels:
      app.kubernetes.io/name: placement-webhook
  policyTypes:
    - Ingress
    - Egress
  ingress:
    - ports:
        - protocol: TCP
          port: 8888
  egress: []
"@
$tmpNp = [System.IO.Path]::GetTempFileName()
try {
    Set-Content -LiteralPath $tmpNp -Value $netpolYaml -Encoding ascii
    Invoke-Kube @("apply","-f",$tmpNp) | Out-Null
}
finally {
    Remove-Item $tmpNp -Force -ErrorAction SilentlyContinue
}

Write-Host "[3/5] Generating CA, server, and scheduler mTLS certificates in $ControlPlane..."
$certScript = @"
set -e
mkdir -p /etc/kubernetes/chrono-tls
cd /etc/kubernetes/chrono-tls
openssl genrsa -out ca.key 2048 >/dev/null 2>&1
openssl req -x509 -new -nodes -key ca.key -subj "/CN=chrono-ca" -days 365 -out ca.crt >/dev/null 2>&1

cat > server.ext <<EOF
subjectAltName=IP:${svcIp},DNS:${ServiceName},DNS:${ServiceName}.${Namespace},DNS:${ServiceName}.${Namespace}.svc,DNS:${ServiceName}.${Namespace}.svc.cluster.local
extendedKeyUsage=serverAuth
EOF
openssl genrsa -out tls.key 2048 >/dev/null 2>&1
openssl req -new -key tls.key -subj "/CN=${ServiceName}.${Namespace}.svc" -out server.csr >/dev/null 2>&1
openssl x509 -req -in server.csr -CA ca.crt -CAkey ca.key -CAcreateserial -out tls.crt -days 365 -extfile server.ext >/dev/null 2>&1

cat > client.ext <<EOF
extendedKeyUsage=clientAuth
EOF
openssl genrsa -out scheduler.key 2048 >/dev/null 2>&1
openssl req -new -key scheduler.key -subj "/CN=kube-scheduler" -out client.csr >/dev/null 2>&1
openssl x509 -req -in client.csr -CA ca.crt -CAkey ca.key -CAcreateserial -out scheduler.crt -days 365 -extfile client.ext >/dev/null 2>&1
chmod 644 ca.crt tls.crt tls.key scheduler.crt scheduler.key
"@
Invoke-Doc @("exec",$ControlPlane,"sh","-c",$certScript) | Out-Null

$tmpTlsDir = Join-Path $env:TEMP ("chrono-tls-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $tmpTlsDir -Force | Out-Null
try {
    foreach ($f in @("ca.crt","tls.crt","tls.key")) {
        Invoke-Doc @("cp","${ControlPlane}:/etc/kubernetes/chrono-tls/$f",(Join-Path $tmpTlsDir $f)) | Out-Null
    }
    Invoke-Kube @("-n",$Namespace,"delete","secret","chrono-tls-certs","--ignore-not-found=true") | Out-Null
    Invoke-Kube @(
        "-n",$Namespace,"create","secret","generic","chrono-tls-certs",
        "--from-file=ca.crt=$(Join-Path $tmpTlsDir 'ca.crt')",
        "--from-file=tls.crt=$(Join-Path $tmpTlsDir 'tls.crt')",
        "--from-file=tls.key=$(Join-Path $tmpTlsDir 'tls.key')"
    ) | Out-Null
}
finally {
    Remove-Item $tmpTlsDir -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host "[4/5] Configuring Chrono Deployment with local mTLS proxy sidecar..."
$proxyCode = @'
import http.client, http.server, ssl

class Proxy(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def _fwd(self, method):
        length = int(self.headers.get("Content-Length", "0") or "0")
        body = self.rfile.read(length) if length > 0 else None
        headers = {}
        if "Content-Type" in self.headers:
            headers["Content-Type"] = self.headers["Content-Type"]
        if body is not None:
            headers["Content-Length"] = str(len(body))
        conn = http.client.HTTPConnection("127.0.0.1", 8889, timeout=10)
        try:
            conn.request(method, self.path, body=body, headers=headers)
            resp = conn.getresponse()
            data = resp.read()
        finally:
            conn.close()
        self.send_response(resp.status)
        self.send_header("Content-Type", resp.getheader("Content-Type", "application/json"))
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)
    def do_GET(self): self._fwd("GET")
    def do_POST(self): self._fwd("POST")
    def log_message(self, fmt, *args): pass

ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
ctx.load_cert_chain("/etc/chrono-tls/tls.crt", "/etc/chrono-tls/tls.key")
ctx.load_verify_locations("/etc/chrono-tls/ca.crt")
ctx.verify_mode = ssl.CERT_REQUIRED
srv = http.server.ThreadingHTTPServer(("0.0.0.0", 8888), Proxy)
srv.socket = ctx.wrap_socket(srv.socket, server_side=True)
srv.serve_forever()
'@
$proxyB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($proxyCode))

$patchObj = @{
    spec = @{
        template = @{
            spec = @{
                volumes = @(
                    @{
                        name = "chrono-tls"
                        secret = @{ secretName = "chrono-tls-certs" }
                    }
                )
                containers = @(
                    @{
                        name = "chrono"
                        image = $liveImage
                        ports = @(@{ name = "internal"; containerPort = 8889; protocol = "TCP" })
                        env = @(
                            @{ name = "CHRONO_HOST"; value = "0.0.0.0" },
                            @{ name = "CHRONO_PORT"; value = "8889" },
                            @{ name = "CHRONO_GPU_RESOURCE_NAME"; value = "nvidia.com/gpu" },
                            @{ name = "CHRONO_SCORING_POLICY"; value = "capacity-binpack" },
                            @{ name = "CHRONO_MAX_REQUEST_BYTES"; value = "1048576" },
                            @{ name = "CHRONO_LOG_LEVEL"; value = "DEBUG" }
                        )
                        livenessProbe = @{
                            httpGet = @{ path = "/healthz"; port = 8889; scheme = "HTTP" }
                            initialDelaySeconds = 5; periodSeconds = 10; timeoutSeconds = 2; failureThreshold = 3
                        }
                        readinessProbe = @{
                            httpGet = @{ path = "/readyz"; port = 8889; scheme = "HTTP" }
                            initialDelaySeconds = 3; periodSeconds = 5; timeoutSeconds = 2; failureThreshold = 3
                        }
                    },
                    @{
                        name = "chrono-tls-proxy"
                        image = $liveImage
                        imagePullPolicy = "IfNotPresent"
                        command = @("python","-c","import base64; exec(base64.b64decode('$proxyB64'))")
                        ports = @(@{ name = "http"; containerPort = 8888; protocol = "TCP" })
                        volumeMounts = @(
                            @{ name = "chrono-tls"; mountPath = "/etc/chrono-tls"; readOnly = $true }
                        )
                        securityContext = @{
                            runAsNonRoot = $true
                            runAsUser = 10001
                            runAsGroup = 10001
                            allowPrivilegeEscalation = $false
                            readOnlyRootFilesystem = $true
                            capabilities = @{ drop = @("ALL") }
                        }
                        resources = @{
                            requests = @{ cpu = "50m"; memory = "32Mi" }
                            limits   = @{ cpu = "200m"; memory = "128Mi" }
                        }
                    }
                )
            }
        }
    }
}
$tmpPatch = [System.IO.Path]::GetTempFileName()
try {
    ($patchObj | ConvertTo-Json -Depth 15) | Set-Content -LiteralPath $tmpPatch -Encoding ascii
    Invoke-Kube @("-n",$Namespace,"patch","deployment",$Deployment,"--type=strategic","--patch-file",$tmpPatch) | Out-Null
}
finally {
    Remove-Item $tmpPatch -Force -ErrorAction SilentlyContinue
}
$prevRoll = $ErrorActionPreference
$ErrorActionPreference = "Continue"
try {
    & kubectl.exe --context $Context -n $Namespace rollout status "deployment/$Deployment" --timeout=45s 2>&1 | Out-Null
    $rollRc = $LASTEXITCODE
}
finally {
    $ErrorActionPreference = $prevRoll
}
if ($rollRc -ne 0) {
    $podsJson = (Invoke-Kube @("-n",$Namespace,"get","pods","-l","app.kubernetes.io/name=placement-webhook","-o","json")) | ConvertFrom-Json
    foreach ($pod in $podsJson.items) {
        if ($pod.metadata.deletionTimestamp) {
            Write-Host "Force-deleting stuck Terminating pod $($pod.metadata.name)..."
            Invoke-Kube @("-n",$Namespace,"delete","pod",$pod.metadata.name,"--grace-period=0","--force") | Out-Null
        }
    }
    Invoke-Kube @("-n",$Namespace,"rollout","status","deployment/$Deployment","--timeout=90s") | Out-Null
}

Write-Host "[5/5] Updating kube-scheduler config and static pod mount for HTTPS/mTLS..."
$schedCfg = @"
apiVersion: kubescheduler.config.k8s.io/v1
kind: KubeSchedulerConfiguration
profiles:
  - schedulerName: "gpu-scheduler"
extenders:
  - urlPrefix: "https://${svcIp}:8888"
    filterVerb: filter
    prioritizeVerb: prioritize
    weight: 5
    httpTimeout: 5s
    nodeCacheCapable: false
    ignorable: false
    tlsConfig:
      insecure: false
      caFile: /etc/kubernetes/chrono-tls/ca.crt
      certFile: /etc/kubernetes/chrono-tls/scheduler.crt
      keyFile: /etc/kubernetes/chrono-tls/scheduler.key
    managedResources:
      - name: "nvidia.com/gpu"
        ignoredByScheduler: false
"@
$schedB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($schedCfg))
$cpPatchPy = @"
import base64
from pathlib import Path
Path('/etc/kubernetes/chrono-tls/kube-scheduler-config.yaml').write_bytes(base64.b64decode('$schedB64'))
mf = Path('/etc/kubernetes/manifests/kube-scheduler.yaml')
txt = mf.read_text()
txt = txt.replace('--config=/etc/kubernetes/chrono-scheduler-config.yaml', '--config=/etc/kubernetes/chrono-tls/kube-scheduler-config.yaml')
if '/etc/kubernetes/chrono-tls\n' not in txt and 'name: chrono-tls' not in txt:
    txt = txt.replace(
        '    volumeMounts:\n',
        '    volumeMounts:\n    - mountPath: /etc/kubernetes/chrono-tls\n      name: chrono-tls\n      readOnly: true\n',
        1
    ).replace(
        '  volumes:\n',
        '  volumes:\n  - hostPath:\n      path: /etc/kubernetes/chrono-tls\n      type: Directory\n    name: chrono-tls\n',
        1
    )
mf.write_text(txt)
"@
$cpPyB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($cpPatchPy))
Invoke-Doc @("exec",$ControlPlane,"python3","-c","import base64; exec(base64.b64decode('$cpPyB64'))") | Out-Null

Write-Host "Waiting for kube-scheduler to become Ready..."
Start-Sleep -Seconds 8
Invoke-Kube @("-n","kube-system","wait","--for=condition=Ready","pod/kube-scheduler-${ControlPlane}","--timeout=120s") | Out-Null

Write-Host "PASS: NetworkPolicy and mTLS/HTTPS transport enabled on $Context."
exit 0
