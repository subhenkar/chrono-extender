# Chrono Production Release Gate Report

- Generated: 2026-12-01T23:52:11.5710642+05:30
- Repository: C:\ENSUC\chrono-extender
- Context: kind-chrono-part3
- Image under review: chrono/placement-webhook:1.0.0-contractfix1
- PASS: 1
- FAIL: 2
- EXTERNAL: 6

| Gate | Status | Detail |
|---|---|---|
| Kubernetes context safety | FAIL | Expected kind-chrono-part3; observed 'kubectl controls the Kubernetes cluster manager.   Find more information at: https://kubernetes.io/docs/reference/kubectl/  Basic Commands (Beginner):   create          Create a resource from a file or from stdin   expose          Take a replication controller, service, deployment or pod and expose it as a new Kubernetes service   run             Run a particular image on the cluster   set             Set specific features on objects  Basic Commands (Intermediate):   explain         Get documentation for a resource   get             Display one or many resources   edit            Edit a resource on the server   delete          Delete resources by file names, stdin, resources and names, or by resources and label selector  Deploy Commands:   rollout         Manage the rollout of a resource   scale           Set a new size for a deployment, replica set, or replication controller   autoscale       Auto-scale a deployment, replica set, stateful set, or replication controller  Cluster Management Commands:   certificate     Modify certificate resources   cluster-info    Display cluster information   top             Display resource (CPU/memory) usage   cordon          Mark node as unschedulable   uncordon        Mark node as schedulable   drain           Drain node in preparation for maintenance   taint           Update the taints on one or more nodes  Troubleshooting and Debugging Commands:   describe        Show details of a specific resource or group of resources   logs            Print the logs for a container in a pod   attach          Attach to a running container   exec            Execute a command in a container   port-forward    Forward one or more local ports to a pod   proxy           Run a proxy to the Kubernetes API server   cp              Copy files and directories to and from containers   auth            Inspect authorization   debug           Create debugging sessions for troubleshooting workloads and nodes   events          List events  Advanced Commands:   diff            Diff the live version against a would-be applied version   apply           Apply a configuration to a resource by file name or stdin   patch           Update fields of a resource   replace         Replace a resource by file name or stdin   wait            Experimental: Wait for a specific condition on one or many resources   kustomize       Build a kustomization target from a directory or URL  Settings Commands:   label           Update the labels on a resource   annotate        Update the annotations on a resource   completion      Output shell completion code for the specified shell (bash, zsh, fish, or powershell)  Subcommands provided by plugins:  Other Commands:   api-resources   Print the supported API resources on the server   api-versions    Print the supported API versions on the server, in the form of "group/version"   config          Modify kubeconfig files   plugin          Provides utilities for interacting with plugins   version         Print the client and server version information  Usage:   kubectl [flags] [options]  Use "kubectl <command> --help" for more information about a given command. Use "kubectl options" for a list of global command-line options (applies to all commands).'. No cluster mutations were made. |
| Scheduler config retrieval | FAIL | Could not discover a running kind control-plane container. |
| NetworkPolicy objects | PASS | 0 NetworkPolicy object(s) found in namespace chrono-system. Presence is verified; effective enforcement still needs dataplane tests. |
| NetworkPolicy enforcement test | EXTERNAL | This read-only audit does not create test pods or mutate network policy. Validate allowed scheduler/API/Chrono flows and denied lateral/egress flows in the target CNI. |
| Container image signature | EXTERNAL | No signature evidence found and cosign is not installed. |
| SBOM evidence | EXTERNAL | No SBOM artifact found and syft is not installed; generation was not possible. |
| Image vulnerability scan | EXTERNAL | No scan artifact found and neither trivy nor grype is installed. |
| Customer change approval | EXTERNAL | Approval-like wording and metadata found in candidate files. A human must authenticate the approver, signature, approval record and applicability to this release. |
| Onsite rollback rehearsal | EXTERNAL | No dedicated rollback rehearsal/exercise evidence file found. A customer/site rehearsal and signed outcome record are required. |

## Evidence files
- C:\ENSUC\chrono-extender\validation\svpq\production-release-gates-20261201-235210\networkpolicies-chrono-system.yaml
- C:\ENSUC\chrono-extender\validation\svpq\production-release-gates-20261201-235210\supply-chain-artifact-inventory.txt
- C:\ENSUC\chrono-extender\validation\svpq\production-release-gates-20261201-235210\customer-approval-candidate-review.txt
- C:\ENSUC\chrono-extender\validation\svpq\production-release-gates-20261201-235210\rollback-rehearsal-candidate-inventory.txt

## Interpretation
- PASS means the specific local artifact/configuration check succeeded; it does not automatically prove customer acceptance.
- FAIL means a local required control was absent, misconfigured or could not be read.
- EXTERNAL means human/customer validation, a trust-policy decision, or a dataplane/onsite test remains necessary.
- This script is read-only. It does not create NetworkPolicies, install scanners, sign images, approve changes or perform a rollback.
