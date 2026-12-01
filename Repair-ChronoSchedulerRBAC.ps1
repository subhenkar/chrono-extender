[CmdletBinding()]
param(
    [string]$Context = "kind-chrono-part3",
    [int]$ReadyTimeoutSeconds = 180
)

$ErrorActionPreference = "Stop"

function Invoke-Kubectl {
    param([string[]]$Arguments)
    & kubectl --context $Context @Arguments
    if ($LASTEXITCODE -ne 0) {
        throw "kubectl $($Arguments -join ' ') failed with exit code $LASTEXITCODE"
    }
}

try {
    Write-Host "Chrono scheduler RBAC repair"
    Write-Host "Context: $Context"

    $current = (& kubectl config current-context 2>$null).Trim()
    if ($LASTEXITCODE -ne 0 -or $current -ne $Context) {
        throw "Current context is '$current', expected '$Context'. Refusing to modify another cluster."
    }

    & kubectl --context $Context get clusterrole system:kube-scheduler -o name
    if ($LASTEXITCODE -ne 0) {
        throw "Kubernetes built-in ClusterRole system:kube-scheduler is missing. Refusing to grant broad permissions."
    }

    Write-Host "`n[1/3] Restore standard scheduler ClusterRoleBinding..."
    $yaml = & kubectl --context $Context create clusterrolebinding system:kube-scheduler `
        --clusterrole=system:kube-scheduler `
        --user=system:kube-scheduler `
        --dry-run=client -o yaml
    if ($LASTEXITCODE -ne 0) { throw "Could not generate scheduler ClusterRoleBinding." }
    $yaml | & kubectl --context $Context apply -f -
    if ($LASTEXITCODE -ne 0) { throw "Could not apply scheduler ClusterRoleBinding." }

    Write-Host "`n[2/3] Restore scheduler authentication ConfigMap reader binding..."
    $yaml = & kubectl --context $Context create rolebinding extension-apiserver-authentication-reader `
        --role=extension-apiserver-authentication-reader `
        --user=system:kube-scheduler `
        --namespace=kube-system `
        --dry-run=client -o yaml
    if ($LASTEXITCODE -ne 0) { throw "Could not generate authentication reader RoleBinding." }
    $yaml | & kubectl --context $Context apply -f -
    if ($LASTEXITCODE -ne 0) { throw "Could not apply authentication reader RoleBinding." }

    Write-Host "`n[3/3] Verify scheduler permissions..."
    foreach ($check in @(
        @("list","nodes"),
        @("list","pods"),
        @("list","services"),
        @("list","persistentvolumes"),
        @("list","persistentvolumeclaims")
    )) {
        & kubectl --context $Context auth can-i $check[0] $check[1] --as=system:kube-scheduler
        if ($LASTEXITCODE -ne 0) { throw "Permission verification command failed for $($check -join ' ')." }
    }

    Write-Host "`nWaiting for all nodes to become Ready..."
    & kubectl --context $Context wait --for=condition=Ready nodes --all --timeout="${ReadyTimeoutSeconds}s"
    if ($LASTEXITCODE -ne 0) {
        Write-Warning "RBAC repaired, but nodes did not all become Ready within the timeout."
        & kubectl --context $Context get nodes -o wide
        & kubectl --context $Context get pods -n kube-system -o wide
        exit 2
    }

    Write-Host "`nPASS: Scheduler RBAC repaired and all Kubernetes nodes are Ready."
    & kubectl --context $Context get nodes -o wide
    exit 0
}
catch {
    Write-Error "CHRONO SCHEDULER RBAC REPAIR FAILED: $_"
    exit 1
}
