# Checkov Baseline

This baseline records findings reviewed for the initial external Azure connector.
It is not copied from another repository and must not grow without review.

- **Owner:** External connector maintainers
- **Recorded:** 2026-12-02
- **Review by:** 2027-06-02

## Accepted Findings

| Resource | Checks | Rationale and residual risk |
| --- | --- | --- |
| Azure Container Registry | `CKV_AZURE_139`, `CKV_AZURE_165`, `CKV_AZURE_166`, `CKV_AZURE_167`, `CKV_AZURE_233`, `CKV_AZURE_237` | Private endpoints, geo-replication, quarantine, retention policies, zone redundancy and dedicated data endpoints all require the Premium SKU. The registry is a Basic staging copy of one OCI image whose SHA-256 and keyless Sigstore bundle Terraform verifies before import. Admin and anonymous access are disabled, the only pull permission is `AcrPull` for the connector's managed identity, and imported tags are locked against writes and deletion. Disabling public networking would also require VNet integration of the Container Apps environment and a self-hosted import path. Residual risk: the registry endpoint is reachable from the internet, and authentication through Entra ID is the only control. |
| Azure Container Registry | `CKV_AZURE_163`, `CKV_AZURE_164` | Vulnerability scanning needs Microsoft Defender for Containers at subscription level, which the module must not enable on the customer's subscription. ACR content trust is deprecated. Image integrity is enforced before import by digest and Sigstore verification against the release workflow identity, and the vendor release pipeline runs `govulncheck`. Residual risk: there is no in-registry rescan after publication. Customers that enable Defender for Containers get scanning automatically. |

At review, either remediate the finding or renew it with current architecture,
cost, provider guidance, and explicit owner approval. Remove remediated checks
from `.checkov.baseline` immediately.
