# SettleFlow Accounts

A restricted ERC-4337 smart account designed for merchant-authorized invoice automation on QDay Aevum.

Main project: [SettleFlow-App](https://github.com/na-veen06/SettleFlow-App)

## Overview

SettleFlowAccount separates unrestricted owner authority from restricted agent execution.

The owner authorizes exact invoice records and defines session permissions. The execution agent can create only invoices that satisfy those permissions.

## Features

- ERC-4337 EntryPoint v0.7 compatibility.
- Owner-controlled smart account execution.
- Restricted ECDSA session keys.
- Session expiration and revocation.
- Session versioning.
- Exact invoice approval identifiers.
- Approval consumption and replay protection.
- Invoice amount, value and count limits.
- Per-operation and cumulative gas budgets.
- EntryPoint deposit management.

## Authorization Model

```mermaid
flowchart TD
    O[Merchant Owner] --> S[Smart Account]
    O --> P[Authorize Session]
    O --> A[Approve Exact Invoices]
    P --> S
    A --> S
    K[Restricted Agent] --> B[QDay Bundler]
    B --> E[EntryPoint]
    E --> S
    S --> V{Permissions Valid?}
    V -->|Yes| I[Create Approved Invoice]
    V -->|No| R[Reject Execution]
```

The agent cannot authorize its own invoice records, increase its permissions or execute arbitrary token transfers.

## Core Functions

| Function | Responsibility |
|---|---|
| execute | Owner or EntryPoint-authorized execution |
| authorizeSessionKey | Configure restricted agent permissions |
| revokeSessionKey | Disable a session and invalidate its version |
| approveInvoices | Authorize exact invoice records |
| revokeInvoiceApproval | Revoke an unused approval |
| executeSessionInvoice | Execute an approved invoice through EntryPoint |
| getDeposit | Read EntryPoint deposit |

Session renewal replaces existing budgets and invalidates approvals associated with previous versions.

## Deployment

| Parameter | Value |
|---|---|
| Network | QDay Aevum Testnet |
| Chain ID | 44005 |
| Solidity | 0.8.28 |
| EVM target | Shanghai |
| EntryPoint | v0.7 |

Smart account address:

```text
0x5C2C2ff65403705180C51C05d62949CFbB404E48
```

[View deployed account](https://explorer-test.qday.info/address/0x5C2C2ff65403705180C51C05d62949CFbB404E48)

Deployment records: `deployments/qday-aevum.md`.

Deployment script: `script/DeploySettleFlowAccount.s.sol`.

## Installation

```bash
git clone --recurse-submodules https://github.com/na-veen06/SettleFlow-Accounts.git

cd SettleFlow-Accounts

forge build
```

## Testing

```bash
forge test

forge coverage
```

Previously completed test runs passed 65 tests.

The Foundry configuration specifies 1,000 fuzz runs.

## Current Limitations

The demonstrated smart account is deployed for one configured merchant.

Permissionless account factory deployment, automated onboarding and production-grade key infrastructure are future improvements.

The account has not received an independent security audit.

## Related Repositories

- [Application](https://github.com/na-veen06/SettleFlow-App)
- [Invoice Contracts](https://github.com/na-veen06/SettleFlow)
- [Execution Service](https://github.com/na-veen06/SettleFlow-Execution)